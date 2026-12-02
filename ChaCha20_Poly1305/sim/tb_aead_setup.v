//======================================================================
// tb_aead_setup.v
// ---------------
// Exercises the setup chain of
// chacha20_poly1305_aead (S_KEYGEN -> S_KEYGEN_WAIT -> S_POLY_INIT ->
// S_POLY_WAIT -> S_AAD) and the start/wait handshake mechanics.
//
// Uses the RFC 8439 2.6.2 key/nonce, for which the Poly1305 one-time
// key (first 32 keystream bytes, counter=0) is known:
//   8ad5a08b905f81cc815040274ab29471a833b637e3fd0da508dbb8e2fdd1a646
//
// Checks that the top-level captures that value into pkey_reg and that
// the FSM reaches S_AAD (i.e. the poly_ready handshake completed).
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_setup;

  reg          clk;
  reg          reset_n;
  reg          start;
  reg          encdec;
  reg  [255:0] key;
  reg  [95:0]  nonce;
  reg  [63:0]  aad_len_bytes;
  reg  [63:0]  pt_len_bytes;
  reg          aad_valid;
  reg  [127:0] aad_block;
  wire         aad_ready;
  reg          din_valid;
  reg  [127:0] din_block;
  wire         din_ready;
  wire [127:0] dout_block;
  wire         dout_valid;
  reg  [127:0] tag_in;
  wire [127:0] tag_out;
  wire         tag_valid;
  wire         busy;
  wire         done;
  wire         auth_ok;

  integer errors = 0;

  // FSM state codes (must match the DUT).
  localparam S_AAD = 4'd5;

  chacha20_poly1305_aead dut (
    .clk(clk), .reset_n(reset_n),
    .start(start), .encdec(encdec),
    .key(key), .nonce(nonce),
    .aad_len_bytes(aad_len_bytes), .pt_len_bytes(pt_len_bytes),
    .aad_valid(aad_valid), .aad_block(aad_block), .aad_ready(aad_ready),
    .din_valid(din_valid), .din_block(din_block), .din_ready(din_ready),
    .dout_block(dout_block), .dout_valid(dout_valid),
    .tag_in(tag_in), .tag_out(tag_out), .tag_valid(tag_valid),
    .busy(busy), .done(done), .auth_ok(auth_ok)
  );

  always #5 clk = ~clk;

  // Human-readable state name.
  function [8*14:1] sname;
    input [3:0] s;
    begin
      case (s)
        4'd0:  sname = "IDLE";
        4'd1:  sname = "KEYGEN";
        4'd2:  sname = "KEYGEN_WAIT";
        4'd3:  sname = "POLY_INIT";
        4'd4:  sname = "POLY_WAIT";
        4'd5:  sname = "AAD";
        default: sname = "later";
      endcase
    end
  endfunction

  // Trace state changes during the run.
  reg [3:0] prev_state;
  always @(posedge clk)
    begin
      if (dut.ctrl_reg !== prev_state)
        begin
          $display("  t=%0t  state -> %0s", $time, sname(dut.ctrl_reg));
          prev_state <= dut.ctrl_reg;
        end
    end

  integer wait_ctr;

  initial begin
    clk = 1'b0; reset_n = 1'b0;
    start = 0; encdec = 1'b1;
    key = 256'h0; nonce = 96'h0;
    aad_len_bytes = 64'h0; pt_len_bytes = 64'h0;
    aad_valid = 0; aad_block = 128'h0;
    din_valid = 0; din_block = 128'h0;
    tag_in = 128'h0;
    prev_state = 4'hf;

    repeat (4) @(negedge clk);
    reset_n = 1'b1;
    @(negedge clk);

    $display("SETUP CHAIN TEST (RFC 8439 2.6.2 key/nonce)");
    key   = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
    nonce = 96'h000000000001020304050607;

    // Kick off.
    @(negedge clk);
    start = 1'b1;
    @(negedge clk);
    start = 1'b0;

    // Wait until the FSM reaches S_AAD (setup done), with a timeout.
    wait_ctr = 0;
    while ((dut.ctrl_reg !== S_AAD) && (wait_ctr < 200))
      begin
        @(negedge clk);
        wait_ctr = wait_ctr + 1;
      end

    if (dut.ctrl_reg !== S_AAD)
      begin
        errors = errors + 1;
        $display("  [FAIL] FSM never reached S_AAD (stuck at %0s)", sname(dut.ctrl_reg));
      end
    else
      $display("  [PASS] reached S_AAD in %0d cycles", wait_ctr);

    // Check the captured one-time key.
    if (dut.pkey_reg === 256'h8ad5a08b905f81cc815040274ab29471a833b637e3fd0da508dbb8e2fdd1a646)
      $display("  [PASS] pkey_reg = %h", dut.pkey_reg);
    else
      begin
        errors = errors + 1;
        $display("  [FAIL] pkey_reg");
        $display("         got = %h", dut.pkey_reg);
        $display("         exp = %h", 256'h8ad5a08b905f81cc815040274ab29471a833b637e3fd0da508dbb8e2fdd1a646);
      end

    $display("----------------------------------------------------");
    if (errors == 0) $display("ALL TESTS PASSED");
    else             $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  initial begin
    #100000;
    $display("TIMEOUT");
    $finish;
  end

endmodule // tb_aead_setup

`default_nettype wire
//======================================================================
// EOF tb_aead_setup.v
//======================================================================
