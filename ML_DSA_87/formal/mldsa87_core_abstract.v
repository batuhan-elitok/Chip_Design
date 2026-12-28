`timescale 1ns/1ps
`default_nettype none
// Abstract unconstrained core stub for formal verification of mldsa87_secure_wrapper & mldsa87_axi_wrapper.
module mldsa87_unified_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [1:0]  op,
    input  wire        pure_mode,
    input  wire [7:0]  ctx_len,
    input  wire [12:0] msg_len,
    input  wire        abort,
    output wire        busy,
    output wire        done,
    output wire        verify_ok,
    output wire        zeroized,
    input  wire        in_valid,
    input  wire [7:0]  in_data,
    output wire        in_ready,
    output wire        out_valid,
    output wire [7:0]  out_data,
    output wire        out_is_secret,
    input  wire        out_ready
);
    (* anyseq *) reg       f_busy;
    (* anyseq *) reg       f_done;
    (* anyseq *) reg       f_verify_ok;
    (* anyseq *) reg       f_zeroized;
    (* anyseq *) reg       f_in_ready;
    (* anyseq *) reg       f_out_valid;
    (* anyseq *) reg [7:0] f_out_data;
    (* anyseq *) reg       f_out_is_secret;

    assign busy          = f_busy;
    assign done          = f_done;
    assign verify_ok     = f_verify_ok;
    assign zeroized      = f_zeroized;
    assign in_ready      = f_in_ready;
    assign out_valid     = f_out_valid;
    assign out_data      = f_out_data;
    assign out_is_secret = f_out_is_secret;
endmodule
`default_nettype wire
