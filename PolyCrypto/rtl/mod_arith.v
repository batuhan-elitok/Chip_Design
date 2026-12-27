`timescale 1ns/1ps
// Unsigned canonical residues in [0,3328].
// Accept when in_valid=1 on a rising edge E0, output at E2 (two clock periods).
// Initiation interval: 1 clock. No backpressure. Synchronous active-low reset.
// REDUCE_IMPL=0: % reference; REDUCE_IMPL=1: Barrett.
module mod_arith #(
    parameter REDUCE_IMPL = 1
)(
    input wire clk,
    input wire rst_n,
    input wire in_valid,
    input wire [1:0] op,       // 00 add, 01 sub, 10 mul, 11 invalid
    input wire [11:0] a,
    input wire [11:0] b,
    output reg out_valid,
    output reg out_error,
    output reg [11:0] result
);
    localparam [12:0] Q13 = 13'd3329;
    localparam [11:0] Q12 = 12'd3329;
    wire [12:0] sum_full = {1'b0,a} + {1'b0,b};
    wire [12:0] add_reduced = (sum_full >= Q13) ? sum_full-Q13 : sum_full;
    wire [12:0] sub_reduced = (a >= b) ? ({1'b0,a}-{1'b0,b}) : ({1'b0,a}+Q13-{1'b0,b});
    wire [23:0] raw_product = a * b;
    reg v0, v1, err0, err1, mul0, mul1;
    reg [11:0] simple0, simple1;
    reg [23:0] product0, product1;
    reg [12:0] quotient1;
    wire [36:0] reciprocal_product = product0 * 13'd5039;
    wire [24:0] q_times = quotient1 * Q12;
    wire [24:0] remainder = {1'b0, product1} - q_times;
    wire [24:0] corrected = (remainder >= 25'd3329) ? remainder-25'd3329 : remainder;
    wire [11:0] mul_result;
    generate
        if (REDUCE_IMPL == 0) begin : gen_reference
            assign mul_result = product1 % 24'd3329;
        end else begin : gen_barrett
            assign mul_result = corrected[11:0];
        end
    endgenerate

    always @(posedge clk) begin
        if (!rst_n) begin
            v0 <= 0; v1 <= 0; out_valid <= 0;
            err0 <= 0; err1 <= 0; out_error <= 0;
            mul0 <= 0; mul1 <= 0;
            simple0 <= 0; simple1 <= 0;
            product0 <= 0; product1 <= 0; quotient1 <= 0; result <= 0;
        end else begin
            // E0: accept input, product and simple arithmetic.
            v0 <= in_valid;
            err0 <= (a >= Q12) || (b >= Q12) || (op == 2'b11);
            mul0 <= (op == 2'b10);
            simple0 <= (op == 2'b01) ? sub_reduced[11:0] : add_reduced[11:0];
            product0 <= raw_product;
            // E1: approximate quotient; align bypass path.
            v1 <= v0; err1 <= err0; mul1 <= mul0;
            simple1 <= simple0; product1 <= product0;
            quotient1 <= reciprocal_product[36:24];
            // E2: final reduction and registered output.
            out_valid <= v1;
            out_error <= v1 && err1;
            if (!v1 || err1) result <= 0;
            else if (mul1) result <= mul_result;
            else result <= simple1;
        end
    end
endmodule
