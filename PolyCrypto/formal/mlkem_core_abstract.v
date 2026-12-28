`timescale 1ns/1ps
`default_nettype none
// Abstract unconstrained core stub for formal verification of mlkem_secure_wrapper & mlkem_axi_wrapper.
// Proving wrapper invariants against an arbitrary symbolic core guarantees they hold for ALL core states.
module mlkem_unified_core #(
    parameter integer IMPL = 1
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,
    input  wire       abort,
    input  wire [1:0] operation,
    output wire       start_ready,
    output wire       busy,
    input  wire       in_valid,
    input  wire [7:0] in_data,
    input  wire       in_last,
    output wire       in_ready,
    output wire       out_valid,
    output wire [7:0] out_data,
    output wire       out_last,
    input  wire       out_ready,
    output wire       done,
    output wire       error
);
    (* anyseq *) reg       f_start_ready;
    (* anyseq *) reg       f_busy;
    (* anyseq *) reg       f_in_ready;
    (* anyseq *) reg       f_out_valid;
    (* anyseq *) reg [7:0] f_out_data;
    (* anyseq *) reg       f_out_last;
    (* anyseq *) reg       f_done;
    (* anyseq *) reg       f_error;

    assign start_ready = f_start_ready;
    assign busy        = f_busy;
    assign in_ready    = f_in_ready;
    assign out_valid   = f_out_valid;
    assign out_data    = f_out_data;
    assign out_last    = f_out_last;
    assign done        = f_done;
    assign error       = f_error;
endmodule
`default_nettype wire
