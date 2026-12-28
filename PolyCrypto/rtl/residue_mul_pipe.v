`timescale 1ns/1ps
`default_nettype none
// 4-stage registered modular multiplier mod q=3329 for canonical operands 0..3328.
// Latency: 4 clock cycles from (a, b) input to canonical output r.
//   IMPL=1 (Barrett, synthesis target):
//     Stage 0: A/B input registers      (packs into DSP48E1 AREG/BREG)
//     Stage 1: x = a * b                (1x DSP48E1 with PREG)
//     Stage 2: qhat = (x * 5039) >> 24  (1x DSP48E1 with PREG)
//     Stage 3: rem = x - qhat * 3329    (1x DSP48E1 multiply-subtract with PREG)
//     Comb out: canonical reduction rem >= 3329 ? rem - 3329 : rem
//   IMPL=0,2,3 (verification models): combinational residue_mul + 4-stage register pipe
//   so all 4 IMPL variants maintain bit-exact and cycle-exact equivalence in testbenches.
module residue_mul_pipe #(parameter integer IMPL=1)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire [11:0] a,
    input  wire [11:0] b,
    output wire [11:0] r
);
    generate
        if (IMPL == 1) begin : g_barrett_pipe
            reg [11:0] a_s0, b_s0;
            reg [23:0] x_s1, x_s2;
            reg [12:0] qhat_s2;
            reg [12:0] rem_s3;

            wire [36:0] recip_w  = {13'd0, x_s1} * 37'd5039;
            wire [24:0] qtimes_w = {12'd0, qhat_s2} * 25'd3329;
            wire [24:0] rem_w    = {1'b0, x_s2} - qtimes_w;

            always @(posedge clk) begin
                if (!rst_n) begin
                    a_s0    <= 12'd0;
                    b_s0    <= 12'd0;
                    x_s1    <= 24'd0;
                    x_s2    <= 24'd0;
                    qhat_s2 <= 13'd0;
                    rem_s3  <= 13'd0;
                end else begin
                    a_s0    <= a;
                    b_s0    <= b;
                    x_s1    <= a_s0 * b_s0;
                    x_s2    <= x_s1;
                    qhat_s2 <= recip_w[36:24];
                    rem_s3  <= rem_w[12:0];
                end
            end

            assign r = (rem_s3 >= 13'd3329) ? (rem_s3 - 13'd3329) : rem_s3[11:0];
        end else begin : g_ref_pipe
            wire [11:0] r_comb;
            residue_mul #(.IMPL(IMPL)) u_comb(.a(a), .b(b), .r(r_comb));
            reg [11:0] d0, d1, d2, d3;
            always @(posedge clk) begin
                if (!rst_n) begin
                    d0 <= 12'd0; d1 <= 12'd0; d2 <= 12'd0; d3 <= 12'd0;
                end else begin
                    d0 <= r_comb; d1 <= d0; d2 <= d1; d3 <= d2;
                end
            end
            assign r = d3;
        end
    endgenerate
endmodule
`default_nettype wire
