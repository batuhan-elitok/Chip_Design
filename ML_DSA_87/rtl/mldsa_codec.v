`timescale 1ns/1ps
`default_nettype none
// ML-DSA-87 streaming bit-packer/unpacker between poly_mem (256 x 24-bit) and byte_mem (8-bit).
//
// Modes:
//   4'd0  CODEC_PACK_T1:     10-bit unsigned -> 320 B
//   4'd1  CODEC_UNPACK_T1:   320 B -> 10-bit unsigned
//   4'd2  CODEC_PACK_T0:     13-bit (4096 - center_q) -> 416 B
//   4'd3  CODEC_UNPACK_T0:   416 B -> (4096 - u) mod q
//   4'd4  CODEC_PACK_ETA:    3-bit  (2 - center_q) -> 96 B
//   4'd5  CODEC_UNPACK_ETA:  96 B  -> (2 - u) mod q
//   4'd6  CODEC_PACK_W1:     4-bit unsigned -> 128 B
//   4'd7  CODEC_PACK_Z:      20-bit (2^19 - center_q) -> 640 B
//   4'd8  CODEC_UNPACK_Z:    640 B -> (2^19 - u) mod q
//   4'd9  CODEC_PACK_HINT:   8 polys [poly_slot..poly_slot+7] -> 83 B (HintBitPack)
//   4'd10 CODEC_UNPACK_HINT: 83 B -> 8 polys [poly_slot..poly_slot+7] + strict FIPS 204 hint_err
module mldsa_codec (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [3:0]  mode,
    input  wire [5:0]  poly_slot,
    input  wire [13:0] byte_base,
    output wire        busy,
    output reg         done,
    output reg         hint_err,

    // poly_mem Port A
    output reg         p_en,
    output reg         p_we,
    output reg  [13:0] p_addr,
    output reg  [23:0] p_din,
    input  wire [23:0] p_dout,

    // byte_mem Port A
    output reg         b_en,
    output reg         b_we,
    output reg  [13:0] b_addr,
    output reg  [7:0]  b_din,
    input  wire [7:0]  b_dout
);
    localparam [22:0] Q      = 23'd8380417;
    localparam [22:0] Q_HALF = 23'd4190208;
    localparam [7:0]  OMEGA  = 8'd75;

    localparam [3:0] CODEC_PACK_T1     = 4'd0;
    localparam [3:0] CODEC_UNPACK_T1   = 4'd1;
    localparam [3:0] CODEC_PACK_T0     = 4'd2;
    localparam [3:0] CODEC_UNPACK_T0   = 4'd3;
    localparam [3:0] CODEC_PACK_ETA    = 4'd4;
    localparam [3:0] CODEC_UNPACK_ETA  = 4'd5;
    localparam [3:0] CODEC_PACK_W1     = 4'd6;
    localparam [3:0] CODEC_PACK_Z      = 4'd7;
    localparam [3:0] CODEC_UNPACK_Z    = 4'd8;
    localparam [3:0] CODEC_PACK_HINT   = 4'd9;
    localparam [3:0] CODEC_UNPACK_HINT = 4'd10;

    localparam [4:0] ST_IDLE        = 5'd0;
    localparam [4:0] ST_PACK_EMIT   = 5'd1;
    localparam [4:0] ST_PACK_LOAD   = 5'd2;
    localparam [4:0] ST_PACK_SHIFT  = 5'd3;
    localparam [4:0] ST_UNPACK_LOOP = 5'd4;
    localparam [4:0] ST_UNPACK_LOAD = 5'd5;
    localparam [4:0] ST_HP_CLR      = 5'd6;
    localparam [4:0] ST_HP_RD       = 5'd7;
    localparam [4:0] ST_HP_CHK      = 5'd8;
    localparam [4:0] ST_HP_OFF      = 5'd9;
    localparam [4:0] ST_HU_CLR      = 5'd10;
    localparam [4:0] ST_HU_RD_END   = 5'd11;
    localparam [4:0] ST_HU_CHK_END  = 5'd12;
    localparam [4:0] ST_HU_RD_IDX   = 5'd13;
    localparam [4:0] ST_HU_WR_POLY  = 5'd14;
    localparam [4:0] ST_HU_PAD_RD   = 5'd15;
    localparam [4:0] ST_HU_PAD_CHK  = 5'd16;
    localparam [4:0] ST_HU_CAP_IDX  = 5'd17;

    reg [4:0]  state;
    reg [3:0]  mode_r;
    reg [5:0]  slot_r;
    reg [13:0] base_r;
    reg [13:0] b_ptr;
    reg [8:0]  idx;
    reg [31:0] bit_acc;
    reg [5:0]  bit_cnt;
    reg [19:0] pack_val_r;

    // Hint state
    reg [2:0]  hk;
    reg [7:0]  h_idx;
    reg [7:0]  h_end;
    reg [7:0]  prev_j;
    reg [7:0]  hu_j_r;
    reg        h_first;

    // Bit-width and bias parameters per mode
    reg [5:0]  width_c;
    reg [19:0] mask_c;
    reg [22:0] bias_c;
    reg        signed_mode_c;

    always @(*) begin
        case (mode_r)
            CODEC_PACK_T1, CODEC_UNPACK_T1: begin
                width_c = 6'd10; mask_c = 20'h003FF; bias_c = 23'd0;      signed_mode_c = 1'b0;
            end
            CODEC_PACK_T0, CODEC_UNPACK_T0: begin
                width_c = 6'd13; mask_c = 20'h01FFF; bias_c = 23'd4096;   signed_mode_c = 1'b1;
            end
            CODEC_PACK_ETA, CODEC_UNPACK_ETA: begin
                width_c = 6'd3;  mask_c = 20'h00007; bias_c = 23'd2;      signed_mode_c = 1'b1;
            end
            CODEC_PACK_W1: begin
                width_c = 6'd4;  mask_c = 20'h0000F; bias_c = 23'd0;      signed_mode_c = 1'b0;
            end
            default: begin // Z
                width_c = 6'd20; mask_c = 20'hFFFFF; bias_c = 23'd524288; signed_mode_c = 1'b1;
            end
        endcase
    end

    // Pack conversion: canonical [0, q-1] -> unsigned [0, 2^width - 1]
    wire [22:0] pc = p_dout[22:0];
    wire [22:0] pack_signed_val = (pc > Q_HALF) ? (bias_c + (Q - pc)) : (bias_c - pc);
    wire [19:0] pack_val = signed_mode_c ? pack_signed_val[19:0] : pc[19:0];

    // Unpack conversion: unsigned u -> canonical [0, q-1]
    wire [19:0] unpack_u = bit_acc[19:0] & mask_c;
    wire [22:0] unpack_signed_q = ({3'd0, unpack_u} <= bias_c) ? (bias_c - {3'd0, unpack_u})
                                                               : (Q + bias_c - {3'd0, unpack_u});
    wire [22:0] unpack_val = signed_mode_c ? unpack_signed_q : {3'd0, unpack_u};

    wire [5:0] cur_hslot = slot_r + {3'd0, hk};

    assign busy = (state != ST_IDLE);

    // Combinational BRAM port control
    always @(*) begin
        p_en   = 1'b0;
        p_we   = 1'b0;
        p_addr = 14'd0;
        p_din  = 24'd0;
        b_en   = 1'b0;
        b_we   = 1'b0;
        b_addr = 14'd0;
        b_din  = 8'd0;

        case (state)
            ST_PACK_EMIT: begin
                if (bit_cnt >= 6'd8) begin
                    b_en   = 1'b1;
                    b_we   = 1'b1;
                    b_addr = b_ptr;
                    b_din  = bit_acc[7:0];
                end else if (idx < 9'd256) begin
                    p_en   = 1'b1;
                    p_addr = {slot_r, idx[7:0]};
                end
            end

            ST_UNPACK_LOOP: begin
                if (bit_cnt >= width_c) begin
                    p_en   = 1'b1;
                    p_we   = 1'b1;
                    p_addr = {slot_r, idx[7:0]};
                    p_din  = {1'b0, unpack_val};
                end else begin
                    b_en   = 1'b1;
                    b_addr = b_ptr;
                end
            end

            ST_HP_CLR: begin
                b_en   = 1'b1;
                b_we   = 1'b1;
                b_addr = base_r + {6'd0, h_idx};
                b_din  = 8'd0;
            end

            ST_HP_RD: begin
                p_en   = 1'b1;
                p_addr = {cur_hslot, idx[7:0]};
            end

            ST_HP_CHK: begin
                if (p_dout[0]) begin
                    b_en   = 1'b1;
                    b_we   = 1'b1;
                    b_addr = base_r + {6'd0, h_idx};
                    b_din  = idx[7:0];
                end
            end

            ST_HP_OFF: begin
                b_en   = 1'b1;
                b_we   = 1'b1;
                b_addr = base_r + 14'd75 + {11'd0, hk};
                b_din  = h_idx;
            end

            ST_HU_CLR: begin
                p_en   = 1'b1;
                p_we   = 1'b1;
                p_addr = {cur_hslot, idx[7:0]};
                p_din  = 24'd0;
            end

            ST_HU_RD_END: begin
                b_en   = 1'b1;
                b_addr = base_r + 14'd75 + {11'd0, hk};
            end

            ST_HU_RD_IDX: begin
                b_en   = 1'b1;
                b_addr = base_r + {6'd0, h_idx};
            end

            ST_HU_WR_POLY: begin
                p_en   = 1'b1;
                p_we   = 1'b1;
                p_addr = {cur_hslot, hu_j_r};
                p_din  = 24'd1;
            end

            ST_HU_PAD_RD: begin
                b_en   = 1'b1;
                b_addr = base_r + {6'd0, h_idx};
            end

            default: ;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state    <= ST_IDLE;
            mode_r   <= 4'd0;
            slot_r   <= 6'd0;
            base_r   <= 14'd0;
            b_ptr    <= 14'd0;
            idx      <= 9'd0;
            bit_acc    <= 32'd0;
            bit_cnt    <= 6'd0;
            pack_val_r <= 20'd0;
            hk       <= 3'd0;
            h_idx    <= 8'd0;
            h_end    <= 8'd0;
            prev_j   <= 8'd0;
            hu_j_r   <= 8'd0;
            h_first  <= 1'b0;
            done     <= 1'b0;
            hint_err <= 1'b0;
        end else begin
            done <= 1'b0;

            case (state)
                ST_IDLE: if (start) begin
                    mode_r   <= mode;
                    slot_r   <= poly_slot;
                    base_r   <= byte_base;
                    b_ptr    <= byte_base;
                    idx      <= 9'd0;
                    bit_acc  <= 32'd0;
                    bit_cnt  <= 6'd0;
                    hk       <= 3'd0;
                    h_idx    <= 8'd0;
                    h_end    <= 8'd0;
                    prev_j   <= 8'd0;
                    h_first  <= 1'b1;
                    hint_err <= 1'b0;

                    case (mode)
                        CODEC_PACK_T1, CODEC_PACK_T0, CODEC_PACK_ETA, CODEC_PACK_W1, CODEC_PACK_Z:
                            state <= ST_PACK_EMIT;
                        CODEC_UNPACK_T1, CODEC_UNPACK_T0, CODEC_UNPACK_ETA, CODEC_UNPACK_Z:
                            state <= ST_UNPACK_LOOP;
                        CODEC_PACK_HINT:
                            state <= ST_HP_CLR;
                        CODEC_UNPACK_HINT:
                            state <= ST_HU_CLR;
                        default:
                            state <= ST_IDLE;
                    endcase
                end

                ST_PACK_EMIT: begin
                    if (bit_cnt >= 6'd8) begin
                        bit_acc <= bit_acc >> 8;
                        bit_cnt <= bit_cnt - 6'd8;
                        b_ptr   <= b_ptr + 14'd1;
                    end else if (idx == 9'd256) begin
                        state <= ST_IDLE;
                        done  <= 1'b1;
                    end else begin
                        state <= ST_PACK_LOAD;
                    end
                end

                ST_PACK_LOAD: begin
                    pack_val_r <= pack_val;
                    state      <= ST_PACK_SHIFT;
                end

                ST_PACK_SHIFT: begin
                    bit_acc <= bit_acc | ({12'd0, pack_val_r} << bit_cnt);
                    bit_cnt <= bit_cnt + width_c;
                    idx     <= idx + 9'd1;
                    state   <= ST_PACK_EMIT;
                end

                ST_UNPACK_LOOP: begin
                    if (bit_cnt >= width_c) begin
                        bit_acc <= bit_acc >> width_c;
                        bit_cnt <= bit_cnt - width_c;
                        if (idx == 9'd255) begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end else begin
                            idx <= idx + 9'd1;
                        end
                    end else begin
                        b_ptr <= b_ptr + 14'd1;
                        state <= ST_UNPACK_LOAD;
                    end
                end

                ST_UNPACK_LOAD: begin
                    bit_acc <= bit_acc | ({24'd0, b_dout} << bit_cnt);
                    bit_cnt <= bit_cnt + 6'd8;
                    state   <= ST_UNPACK_LOOP;
                end

                // ---- HintBitPack ----
                ST_HP_CLR: begin
                    if (h_idx == 8'd82) begin
                        h_idx <= 8'd0;
                        hk    <= 3'd0;
                        idx   <= 9'd0;
                        state <= ST_HP_RD;
                    end else begin
                        h_idx <= h_idx + 8'd1;
                    end
                end

                ST_HP_RD: begin
                    state <= ST_HP_CHK;
                end

                ST_HP_CHK: begin
                    if (p_dout[0])
                        h_idx <= h_idx + 8'd1;
                    if (idx == 9'd255) begin
                        state <= ST_HP_OFF;
                    end else begin
                        idx   <= idx + 9'd1;
                        state <= ST_HP_RD;
                    end
                end

                ST_HP_OFF: begin
                    if (hk == 3'd7) begin
                        state <= ST_IDLE;
                        done  <= 1'b1;
                    end else begin
                        hk    <= hk + 3'd1;
                        idx   <= 9'd0;
                        state <= ST_HP_RD;
                    end
                end

                // ---- HintBitUnpack (strict FIPS 204 Algorithm 21) ----
                ST_HU_CLR: begin
                    if (idx == 9'd255) begin
                        idx <= 9'd0;
                        if (hk == 3'd7) begin
                            hk    <= 3'd0;
                            h_idx <= 8'd0;
                            state <= ST_HU_RD_END;
                        end else begin
                            hk <= hk + 3'd1;
                        end
                    end else begin
                        idx <= idx + 9'd1;
                    end
                end

                ST_HU_RD_END: begin
                    state <= ST_HU_CHK_END;
                end

                ST_HU_CHK_END: begin
                    if (b_dout < h_idx || b_dout > OMEGA) begin
                        hint_err <= 1'b1;
                        state    <= ST_IDLE;
                        done     <= 1'b1;
                    end else begin
                        h_end   <= b_dout;
                        h_first <= 1'b1;
                        if (h_idx == b_dout) begin
                            if (hk == 3'd7) begin
                                if (h_idx == OMEGA) begin
                                    state <= ST_IDLE;
                                    done  <= 1'b1;
                                end else begin
                                    state <= ST_HU_PAD_RD;
                                end
                            end else begin
                                hk    <= hk + 3'd1;
                                state <= ST_HU_RD_END;
                            end
                        end else begin
                            state <= ST_HU_RD_IDX;
                        end
                    end
                end

                ST_HU_RD_IDX: begin
                    state <= ST_HU_CAP_IDX;
                end

                ST_HU_CAP_IDX: begin
                    if (!h_first && (b_dout <= prev_j)) begin
                        hint_err <= 1'b1;
                        state    <= ST_IDLE;
                        done     <= 1'b1;
                    end else begin
                        hu_j_r <= b_dout;
                        state  <= ST_HU_WR_POLY;
                    end
                end

                ST_HU_WR_POLY: begin
                    prev_j  <= hu_j_r;
                    h_first <= 1'b0;
                    if (h_idx + 8'd1 == h_end) begin
                        h_idx <= h_end;
                        if (hk == 3'd7) begin
                            if (h_end == OMEGA) begin
                                state <= ST_IDLE;
                                done  <= 1'b1;
                            end else begin
                                state <= ST_HU_PAD_RD;
                            end
                        end else begin
                            hk    <= hk + 3'd1;
                            state <= ST_HU_RD_END;
                        end
                    end else begin
                        h_idx <= h_idx + 8'd1;
                        state <= ST_HU_RD_IDX;
                    end
                end

                ST_HU_PAD_RD: begin
                    state <= ST_HU_PAD_CHK;
                end

                ST_HU_PAD_CHK: begin
                    if (b_dout != 8'd0) begin
                        hint_err <= 1'b1;
                        state    <= ST_IDLE;
                        done     <= 1'b1;
                    end else if (h_idx + 8'd1 == OMEGA) begin
                        state <= ST_IDLE;
                        done  <= 1'b1;
                    end else begin
                        h_idx <= h_idx + 8'd1;
                        state <= ST_HU_PAD_RD;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
