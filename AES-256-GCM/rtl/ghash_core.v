`timescale 1ns/1ps
`default_nettype none
// Compact iterative NIST SP 800-38D GF(2^128) GHASH engine (Radix-16, 4 bits/cycle).
// Computes Y_next = (Y_prev ^ block_in) * H mod (x^128 + x^7 + x^2 + x + 1) in 33 cycles.
module ghash_core (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         zeroize,
    input  wire         init_h,
    input  wire [127:0] h_in,
    input  wire         clear_y,
    input  wire         start,
    input  wire [127:0] block_in,
    output wire         busy,
    output reg          done,
    output wire [127:0] y_out
);
    localparam [127:0] R_POLY = 128'hE100_0000_0000_0000_0000_0000_0000_0000;

    reg         active;
    reg  [4:0]  step_cnt; // 0..31 (32 cycles x 4 bits = 128 bits)
    reg  [127:0] h_reg;
    reg  [127:0] y_reg;
    reg  [127:0] x_reg;
    reg  [127:0] z_reg;
    reg  [127:0] v_reg;

    assign busy  = active;
    assign y_out = y_reg;

    // 4-bit (Radix-16) unrolled GF(2^128) multiplication step (SP 800-38D Alg. 1)
    wire [127:0] z1 = x_reg[127] ? (z_reg ^ v_reg) : z_reg;
    wire [127:0] v1 = v_reg[0]   ? ({1'b0, v_reg[127:1]} ^ R_POLY) : {1'b0, v_reg[127:1]};

    wire [127:0] z2 = x_reg[126] ? (z1 ^ v1) : z1;
    wire [127:0] v2 = v1[0]      ? ({1'b0, v1[127:1]} ^ R_POLY) : {1'b0, v1[127:1]};

    wire [127:0] z3 = x_reg[125] ? (z2 ^ v2) : z2;
    wire [127:0] v3 = v2[0]      ? ({1'b0, v2[127:1]} ^ R_POLY) : {1'b0, v2[127:1]};

    wire [127:0] z4 = x_reg[124] ? (z3 ^ v3) : z3;
    wire [127:0] v4 = v3[0]      ? ({1'b0, v3[127:1]} ^ R_POLY) : {1'b0, v3[127:1]};

    always @(posedge clk) begin
        if (!rst_n || zeroize) begin
            active   <= 1'b0;
            step_cnt <= 5'd0;
            h_reg    <= 128'd0;
            y_reg    <= 128'd0;
            x_reg    <= 128'd0;
            z_reg    <= 128'd0;
            v_reg    <= 128'd0;
            done     <= 1'b0;
        end else begin
            done <= 1'b0;
            if (init_h && !active) begin
                h_reg <= h_in;
            end
            if (clear_y && !active) begin
                y_reg <= 128'd0;
            end

            if (!active) begin
                if (start) begin
                    active   <= 1'b1;
                    step_cnt <= 5'd0;
                    x_reg    <= (clear_y ? 128'd0 : y_reg) ^ block_in;
                    z_reg    <= 128'd0;
                    v_reg    <= init_h ? h_in : h_reg;
                end
            end else begin
                x_reg <= {x_reg[123:0], 4'b0000};
                z_reg <= z4;
                v_reg <= v4;
                if (step_cnt == 5'd31) begin
                    y_reg    <= z4;
                    active   <= 1'b0;
                    step_cnt <= 5'd0;
                    done     <= 1'b1;
                    x_reg    <= 128'd0;
                    z_reg    <= 128'd0;
                    v_reg    <= 128'd0;
                end else begin
                    step_cnt <= step_cnt + 5'd1;
                end
            end
        end
    end
endmodule
`default_nettype wire
