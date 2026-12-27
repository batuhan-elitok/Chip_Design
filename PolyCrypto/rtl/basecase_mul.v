`timescale 1ns/1ps
// Standalone FIPS 203 quadratic product, combinational parallel baseline.
// Not connected to ntt_core yet; no whole-polynomial multiplication RTL claim.
module basecase_mul #(parameter integer IMPL=1)(
    input wire [11:0] a0,a1,b0,b1,
    input wire [6:0] pair_index,
    output wire [11:0] c0,c1
);
    wire [11:0] g,p00,p11,p01,p10,pg;
    wire [12:0] s0={1'b0,p00}+{1'b0,pg};
    wire [12:0] s1={1'b0,p01}+{1'b0,p10};
    twiddle_rom rom(1'b1,pair_index,g);
    residue_mul #(.IMPL(IMPL)) m0(a0,b0,p00),m1(a1,b1,p11),m2(a0,b1,p01),m3(a1,b0,p10),m4(p11,g,pg);
    assign c0=(s0>=13'd3329)?s0-13'd3329:s0;
    assign c1=(s1>=13'd3329)?s1-13'd3329:s1;
endmodule
