`timescale 1ns/1ps
// Canonical-domain FIPS 203 butterfly. mode=0 forward, mode=1 inverse.
// Shared single modular multiplier in both modes. No validity/clock at this level.
module butterfly #(parameter integer IMPL=1)(
    input wire inverse,
    input wire [11:0] u,v,z,
    output wire [11:0] y0,y1
);
    function [11:0] madd;
        input [11:0] a,b;
        reg [12:0] s;
        begin s={1'b0,a}+{1'b0,b}; madd=(s>=13'd3329)?s-13'd3329:s; end
    endfunction
    function [11:0] msub;
        input [11:0] a,b;
        begin msub=(a>=b)?({1'b0,a}-{1'b0,b}):({1'b0,a}+13'd3329-{1'b0,b}); end
    endfunction
    wire [11:0] mul_in = inverse ? msub(v,u) : v;
    wire [11:0] t;
    residue_mul #(.IMPL(IMPL)) mult(mul_in,z,t);
    assign y0=inverse?madd(u,v):madd(u,t);
    assign y1=inverse?t:msub(u,t);
endmodule
