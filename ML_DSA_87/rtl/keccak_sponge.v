`timescale 1ns/1ps
`default_nettype none
// SHA3-256/512, SHAKE128/256 byte-stream sponge with 64-bit lane-buffered absorb/squeeze.
// Supports arbitrary XOF streaming (xof_len = 32'hFFFF_FFFF) terminated via synchronous `abort`,
// which immediately returns to IDLE and zeroizes the 1600-bit state and lane buffers.
module keccak_sponge (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        abort,
    input  wire        start,
    input  wire [1:0]  mode,      // 0:SHA3-256, 1:SHA3-512, 2:SHAKE128, 3:SHAKE256
    input  wire [31:0] msg_len,
    input  wire [31:0] xof_len,
    output wire        start_ready,
    output wire        busy,
    input  wire        in_valid,
    input  wire [7:0]  in_data,
    output wire        in_ready,
    output wire        out_valid,
    output wire [7:0]  out_data,
    input  wire        out_ready,
    output reg         done
);
    localparam [2:0] IDLE = 3'd0, ABSORB = 3'd1, PAD = 3'd2, PERM = 3'd3, SQUEEZE = 3'd4;

    reg  [2:0]    state, resume;
    reg  [1599:0] s;
    wire [1599:0] next_s;
    reg  [63:0]   abuf, sbuf;
    reg  [7:0]    pos, rate, suffix;
    reg  [4:0]    round_idx;
    reg  [31:0]   left_in, left_out;

    wire [7:0] last_pos  = rate - 8'd1;
    wire [4:0] lane_idx  = pos[7:3];
    wire [2:0] byte_idx  = pos[2:0];
    wire [4:0] last_lane = last_pos[7:3];

    function [63:0] lane_read;
        input [1599:0] st;
        input [4:0]    li;
        begin
            case (li)
                5'd0:  lane_read = st[   0 +: 64];
                5'd1:  lane_read = st[  64 +: 64];
                5'd2:  lane_read = st[ 128 +: 64];
                5'd3:  lane_read = st[ 192 +: 64];
                5'd4:  lane_read = st[ 256 +: 64];
                5'd5:  lane_read = st[ 320 +: 64];
                5'd6:  lane_read = st[ 384 +: 64];
                5'd7:  lane_read = st[ 448 +: 64];
                5'd8:  lane_read = st[ 512 +: 64];
                5'd9:  lane_read = st[ 576 +: 64];
                5'd10: lane_read = st[ 640 +: 64];
                5'd11: lane_read = st[ 704 +: 64];
                5'd12: lane_read = st[ 768 +: 64];
                5'd13: lane_read = st[ 832 +: 64];
                5'd14: lane_read = st[ 896 +: 64];
                5'd15: lane_read = st[ 960 +: 64];
                5'd16: lane_read = st[1024 +: 64];
                5'd17: lane_read = st[1088 +: 64];
                5'd18: lane_read = st[1152 +: 64];
                5'd19: lane_read = st[1216 +: 64];
                5'd20: lane_read = st[1280 +: 64];
                default: lane_read = 64'd0;
            endcase
        end
    endfunction

    wire [63:0] abuf_next = abuf | ({56'd0, in_data} << {byte_idx, 3'd0});
    wire [63:0] pad_word  = abuf ^ ({56'd0, suffix}  << {byte_idx, 3'd0});
    wire [63:0] sbuf_next = lane_read(s, lane_idx + 5'd1);
    integer li;

    keccak_round kr (
        .state_in  (s),
        .round_idx (round_idx),
        .state_out (next_s)
    );

    assign start_ready = (state == IDLE);
    assign busy        = (state != IDLE);
    assign in_ready    = (state == ABSORB);
    assign out_valid   = (state == SQUEEZE);
    assign out_data    = out_valid ? sbuf[{byte_idx, 3'd0} +: 8] : 8'd0;

    always @(posedge clk) begin
        if (!rst_n || abort) begin
            state     <= IDLE;
            resume    <= IDLE;
            s         <= 1600'd0;
            abuf      <= 64'd0;
            sbuf      <= 64'd0;
            pos       <= 8'd0;
            rate      <= 8'd0;
            suffix    <= 8'd0;
            round_idx <= 5'd0;
            left_in   <= 32'd0;
            left_out  <= 32'd0;
            done      <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    s       <= 1600'd0;
                    abuf    <= 64'd0;
                    sbuf    <= 64'd0;
                    pos     <= 8'd0;
                    left_in <= msg_len;
                    case (mode)
                        2'd0: begin rate <= 8'd136; suffix <= 8'd6;  left_out <= 32'd32;   end
                        2'd1: begin rate <= 8'd72;  suffix <= 8'd6;  left_out <= 32'd64;   end
                        2'd2: begin rate <= 8'd168; suffix <= 8'd31; left_out <= xof_len;  end
                        2'd3: begin rate <= 8'd136; suffix <= 8'd31; left_out <= xof_len;  end
                    endcase
                    state <= (msg_len == 32'd0) ? PAD : ABSORB;
                end

                ABSORB: if (in_valid) begin
                    left_in <= left_in - 32'd1;
                    if (byte_idx == 3'd7) begin
                        for (li = 0; li < 21; li = li + 1) begin
                            if (lane_idx == li[4:0])
                                s[64*li +: 64] <= s[64*li +: 64] ^ abuf_next;
                        end
                        abuf <= 64'd0;
                    end else begin
                        abuf <= abuf_next;
                    end
                    if (pos == last_pos) begin
                        pos       <= 8'd0;
                        round_idx <= 5'd0;
                        state     <= PERM;
                        resume    <= (left_in == 32'd1) ? PAD : ABSORB;
                    end else begin
                        pos <= pos + 8'd1;
                        if (left_in == 32'd1) state <= PAD;
                    end
                end

                PAD: begin
                    for (li = 0; li < 21; li = li + 1) begin
                        if (lane_idx == li[4:0] && last_lane == li[4:0])
                            s[64*li +: 64] <= s[64*li +: 64] ^ pad_word ^ 64'h8000_0000_0000_0000;
                        else if (lane_idx == li[4:0])
                            s[64*li +: 64] <= s[64*li +: 64] ^ pad_word;
                        else if (last_lane == li[4:0])
                            s[64*li +: 64] <= s[64*li +: 64] ^ 64'h8000_0000_0000_0000;
                    end
                    abuf      <= 64'd0;
                    pos       <= 8'd0;
                    round_idx <= 5'd0;
                    state     <= PERM;
                    resume    <= SQUEEZE;
                end

                PERM: begin
                    s <= next_s;
                    if (round_idx == 5'd23) begin
                        if (resume == SQUEEZE && left_out == 32'd0) begin
                            state <= IDLE;
                            done  <= 1'b1;
                            s     <= 1600'd0;
                            abuf  <= 64'd0;
                            sbuf  <= 64'd0;
                        end else begin
                            state <= resume;
                            if (resume == SQUEEZE) sbuf <= next_s[63:0];
                        end
                    end else begin
                        round_idx <= round_idx + 5'd1;
                    end
                end

                SQUEEZE: if (out_ready) begin
                    if (left_out != 32'hFFFF_FFFF)
                        left_out <= left_out - 32'd1;
                    if (left_out == 32'd1) begin
                        state <= IDLE;
                        done  <= 1'b1;
                        s     <= 1600'd0;
                        abuf  <= 64'd0;
                        sbuf  <= 64'd0;
                        pos   <= 8'd0;
                    end else if (pos == last_pos) begin
                        pos       <= 8'd0;
                        round_idx <= 5'd0;
                        state     <= PERM;
                        resume    <= SQUEEZE;
                    end else begin
                        pos <= pos + 8'd1;
                        if (byte_idx == 3'd7) sbuf <= sbuf_next;
                    end
                end

                default: begin
                    state <= IDLE;
                    s     <= 1600'd0;
                    abuf  <= 64'd0;
                    sbuf  <= 64'd0;
                end
            endcase
        end
    end
endmodule
`default_nettype wire
