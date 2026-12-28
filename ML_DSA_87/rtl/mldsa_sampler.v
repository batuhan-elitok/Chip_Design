`timescale 1ns/1ps
`default_nettype none
// ML-DSA-87 streaming polynomial sampler directly from keccak_sponge output to poly_mem BRAM.
//
// Modes:
//   2'd0 SAMP_REJ_NTT:     ExpandA (RejNTTPoly) from SHAKE128 (3B -> 23-bit < q)
//   2'd1 SAMP_REJ_ETA:     ExpandS (RejBoundedPoly, eta=2) from SHAKE256 (nibbles < 15 -> 2 - n%5)
//   2'd2 SAMP_EXPAND_MASK: ExpandMask (gamma1 = 2^19) from SHAKE256 (640B -> 256 x 20-bit)
//   2'd3 SAMP_IN_BALL:     SampleInBall (tau = 60) from SHAKE256(c_tilde)
//
// Note: Caller should pulse keccak_sponge.abort when `done` asserts on XOF modes.
module mldsa_sampler (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [1:0]  mode,
    input  wire [5:0]  dst_slot,
    output wire        busy,
    output reg         done,

    // Keccak squeeze byte stream
    input  wire        s_valid,
    input  wire [7:0]  s_data,
    output wire        s_ready,

    // Synchronous TDP poly_mem interface
    output reg         pa_en,
    output reg         pa_we,
    output reg  [13:0] pa_addr,
    output reg  [23:0] pa_din,
    input  wire [23:0] pa_dout,

    output reg         pb_en,
    output reg         pb_we,
    output reg  [13:0] pb_addr,
    output reg  [23:0] pb_din
);
    localparam [22:0] Q       = 23'd8380417;
    localparam [22:0] Q_M1    = 23'd8380416;
    localparam [22:0] Q_M2    = 23'd8380415;
    localparam [22:0] GAMMA1  = 23'd524288;

    localparam [1:0] SAMP_REJ_NTT     = 2'd0;
    localparam [1:0] SAMP_REJ_ETA     = 2'd1;
    localparam [1:0] SAMP_EXPAND_MASK = 2'd2;
    localparam [1:0] SAMP_IN_BALL     = 2'd3;

    localparam [3:0] ST_IDLE      = 4'd0;
    localparam [3:0] ST_NTT_GET   = 4'd1;
    localparam [3:0] ST_ETA_GET   = 4'd2;
    localparam [3:0] ST_ETA_LO    = 4'd3;
    localparam [3:0] ST_ETA_HI    = 4'd4;
    localparam [3:0] ST_MASK_RUN  = 4'd5;
    localparam [3:0] ST_BALL_CLR  = 4'd6;
    localparam [3:0] ST_BALL_SIGN = 4'd7;
    localparam [3:0] ST_BALL_DRAW = 4'd8;
    localparam [3:0] ST_BALL_RD   = 4'd9;
    localparam [3:0] ST_BALL_SWAP = 4'd10;

    reg [3:0]  state;
    reg [5:0]  dst_r;
    reg [8:0]  idx;
    reg [2:0]  bcnt;
    reg [7:0]  b0, b1;
    reg [31:0] bit_acc;
    reg [5:0]  bit_cnt;
    reg [63:0] signs;
    reg [7:0]  ball_i, ball_j;

    function [22:0] eta2_map;
        input [3:0] n;
        begin
            case (n)
                4'd0, 4'd5, 4'd10: eta2_map = 23'd2;
                4'd1, 4'd6, 4'd11: eta2_map = 23'd1;
                4'd2, 4'd7, 4'd12: eta2_map = 23'd0;
                4'd3, 4'd8, 4'd13: eta2_map = Q_M1;
                default:           eta2_map = Q_M2; // 4, 9, 14
            endcase
        end
    endfunction

    wire [22:0] rej_z     = {s_data[6:0], b1, b0};
    wire [19:0] mask_u    = bit_acc[19:0];
    wire [22:0] mask_val  = ({3'd0, mask_u} <= GAMMA1) ? (GAMMA1 - {3'd0, mask_u})
                                                       : (Q + GAMMA1 - {3'd0, mask_u});
    wire [22:0] ball_sign = signs[0] ? Q_M1 : 23'd1;

    assign busy = (state != ST_IDLE);
    assign s_ready = (state == ST_NTT_GET)   ||
                     (state == ST_ETA_GET)   ||
                     (state == ST_MASK_RUN && bit_cnt < 6'd20) ||
                     (state == ST_BALL_SIGN) ||
                     (state == ST_BALL_DRAW);

    // Combinational BRAM port control
    always @(*) begin
        pa_en   = 1'b0;
        pa_we   = 1'b0;
        pa_addr = 14'd0;
        pa_din  = 24'd0;
        pb_en   = 1'b0;
        pb_we   = 1'b0;
        pb_addr = 14'd0;
        pb_din  = 24'd0;

        case (state)
            ST_NTT_GET: begin
                if (s_valid && bcnt == 3'd2 && rej_z < Q) begin
                    pa_en   = 1'b1;
                    pa_we   = 1'b1;
                    pa_addr = {dst_r, idx[7:0]};
                    pa_din  = {1'b0, rej_z};
                end
            end

            ST_ETA_LO: begin
                if (b0[3:0] < 4'd15) begin
                    pa_en   = 1'b1;
                    pa_we   = 1'b1;
                    pa_addr = {dst_r, idx[7:0]};
                    pa_din  = {1'b0, eta2_map(b0[3:0])};
                end
            end

            ST_ETA_HI: begin
                if (b0[7:4] < 4'd15) begin
                    pa_en   = 1'b1;
                    pa_we   = 1'b1;
                    pa_addr = {dst_r, idx[7:0]};
                    pa_din  = {1'b0, eta2_map(b0[7:4])};
                end
            end

            ST_MASK_RUN: begin
                if (bit_cnt >= 6'd20) begin
                    pa_en   = 1'b1;
                    pa_we   = 1'b1;
                    pa_addr = {dst_r, idx[7:0]};
                    pa_din  = {1'b0, mask_val};
                end
            end

            ST_BALL_CLR: begin
                pa_en   = 1'b1;
                pa_we   = 1'b1;
                pa_addr = {dst_r, idx[7:0]};
                pa_din  = 24'd0;
            end

            ST_BALL_RD: begin
                pa_en   = 1'b1;
                pa_addr = {dst_r, ball_j};
            end

            ST_BALL_SWAP: begin
                if (ball_j == ball_i) begin
                    pa_en   = 1'b1;
                    pa_we   = 1'b1;
                    pa_addr = {dst_r, ball_i};
                    pa_din  = {1'b0, ball_sign};
                end else begin
                    pa_en   = 1'b1;
                    pa_we   = 1'b1;
                    pa_addr = {dst_r, ball_i};
                    pa_din  = pa_dout;
                    pb_en   = 1'b1;
                    pb_we   = 1'b1;
                    pb_addr = {dst_r, ball_j};
                    pb_din  = {1'b0, ball_sign};
                end
            end

            default: ;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state   <= ST_IDLE;
            dst_r   <= 6'd0;
            idx     <= 9'd0;
            bcnt    <= 3'd0;
            b0      <= 8'd0;
            b1      <= 8'd0;
            bit_acc <= 32'd0;
            bit_cnt <= 6'd0;
            signs   <= 64'd0;
            ball_i  <= 8'd0;
            ball_j  <= 8'd0;
            done    <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                ST_IDLE: if (start) begin
                    dst_r   <= dst_slot;
                    idx     <= 9'd0;
                    bcnt    <= 3'd0;
                    bit_acc <= 32'd0;
                    bit_cnt <= 6'd0;
                    signs   <= 64'd0;
                    case (mode)
                        SAMP_REJ_NTT:     state <= ST_NTT_GET;
                        SAMP_REJ_ETA:     state <= ST_ETA_GET;
                        SAMP_EXPAND_MASK: state <= ST_MASK_RUN;
                        SAMP_IN_BALL:     state <= ST_BALL_CLR;
                    endcase
                end

                ST_NTT_GET: if (s_valid) begin
                    if (bcnt == 3'd0) begin
                        b0   <= s_data;
                        bcnt <= 3'd1;
                    end else if (bcnt == 3'd1) begin
                        b1   <= s_data;
                        bcnt <= 3'd2;
                    end else begin
                        bcnt <= 3'd0;
                        if (rej_z < Q) begin
                            if (idx == 9'd255) begin
                                state <= ST_IDLE;
                                done  <= 1'b1;
                            end else begin
                                idx <= idx + 9'd1;
                            end
                        end
                    end
                end

                ST_ETA_GET: if (s_valid) begin
                    b0    <= s_data;
                    state <= ST_ETA_LO;
                end

                ST_ETA_LO: begin
                    if (b0[3:0] < 4'd15) begin
                        if (idx == 9'd255) begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end else begin
                            idx   <= idx + 9'd1;
                            state <= ST_ETA_HI;
                        end
                    end else begin
                        state <= ST_ETA_HI;
                    end
                end

                ST_ETA_HI: begin
                    if (b0[7:4] < 4'd15) begin
                        if (idx == 9'd255) begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end else begin
                            idx   <= idx + 9'd1;
                            state <= ST_ETA_GET;
                        end
                    end else begin
                        state <= ST_ETA_GET;
                    end
                end

                ST_MASK_RUN: begin
                    if (bit_cnt >= 6'd20) begin
                        bit_acc <= bit_acc >> 20;
                        bit_cnt <= bit_cnt - 6'd20;
                        if (idx == 9'd255) begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end else begin
                            idx <= idx + 9'd1;
                        end
                    end else if (s_valid) begin
                        bit_acc <= bit_acc | ({24'd0, s_data} << bit_cnt);
                        bit_cnt <= bit_cnt + 6'd8;
                    end
                end

                ST_BALL_CLR: begin
                    if (idx == 9'd255) begin
                        idx   <= 9'd0;
                        bcnt  <= 3'd0;
                        state <= ST_BALL_SIGN;
                    end else begin
                        idx <= idx + 9'd1;
                    end
                end

                ST_BALL_SIGN: if (s_valid) begin
                    signs[{bcnt, 3'd0} +: 8] <= s_data;
                    if (bcnt == 3'd7) begin
                        ball_i <= 8'd196; // 256 - TAU (60)
                        state  <= ST_BALL_DRAW;
                    end else begin
                        bcnt <= bcnt + 3'd1;
                    end
                end

                ST_BALL_DRAW: if (s_valid) begin
                    if (s_data <= ball_i) begin
                        ball_j <= s_data;
                        state  <= ST_BALL_RD;
                    end
                end

                ST_BALL_RD: begin
                    state <= ST_BALL_SWAP;
                end

                ST_BALL_SWAP: begin
                    signs <= {1'b0, signs[63:1]};
                    if (ball_i == 8'd255) begin
                        state <= ST_IDLE;
                        done  <= 1'b1;
                    end else begin
                        ball_i <= ball_i + 8'd1;
                        state  <= ST_BALL_DRAW;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
