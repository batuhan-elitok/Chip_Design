`timescale 1ns/1ps
`default_nettype none
// Vivado UG901-compliant synchronous True Dual-Port Block RAM (WRITE_FIRST).
// No reset on memory array or output registers to guarantee BRAM inference.
module dp_bram_sync #(
    parameter integer DEPTH  = 16384,
    parameter integer ADDR_W = 14,
    parameter integer DATA_W = 24
)(
    input  wire              clk,
    input  wire              en_a,
    input  wire              we_a,
    input  wire [ADDR_W-1:0] addr_a,
    input  wire [DATA_W-1:0] din_a,
    output reg  [DATA_W-1:0] dout_a,
    input  wire              en_b,
    input  wire              we_b,
    input  wire [ADDR_W-1:0] addr_b,
    input  wire [DATA_W-1:0] din_b,
    output reg  [DATA_W-1:0] dout_b
);
    (* ram_style = "block" *) reg [DATA_W-1:0] mem [0:DEPTH-1];

    always @(posedge clk) begin
        if (en_a) begin
            if (we_a) begin
                mem[addr_a] <= din_a;
                dout_a      <= din_a;
            end else begin
                dout_a      <= mem[addr_a];
            end
        end
    end

    always @(posedge clk) begin
        if (en_b) begin
            if (we_b) begin
                mem[addr_b] <= din_b;
                dout_b      <= din_b;
            end else begin
                dout_b      <= mem[addr_b];
            end
        end
    end
endmodule
`default_nettype wire
