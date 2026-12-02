//======================================================================
// tb_aead_aad.v
// -------------
// Tests AAD streaming through S_AAD / S_AAD_WAIT.
//
// Setup uses the RFC 8439 2.6.2 key/nonce (one-time key known). Then a
// 12-byte AAD (RFC 8439 2.8.2 AAD: 50 51 52 53 c0 c1 c2 c3 c4 c5 c6 c7)
// is streamed - a single partial block, exercising zero padding.
//
// Checks (self-contained):
//   * exactly 1 block fed to poly (poly_next pulses in S_AAD),
//   * the fed block is correctly zero-padded (low 4 bytes cleared),
//   * aad_rem reaches 0 and the FSM advances to the payload phase.
// Also dumps the poly accumulator h limbs for an external congruence
// check (h mod p == acc mod p).
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_aad;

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

  localparam S_AAD     = 4'd5;
  localparam S_TEXT_IN = 4'd7;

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

  // Count blocks fed to poly during AAD, and capture the fed value.
  integer      feed_count;
  reg [127:0]  last_fed_block;
  always @(posedge clk)
    begin
      if ((dut.ctrl_reg == S_AAD) && dut.poly_next)
        begin
          feed_count     = feed_count + 1;
          last_fed_block <= dut.poly_block;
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
    feed_count = 0; last_fed_block = 128'h0;

    repeat (4) @(negedge clk);
    reset_n = 1'b1;
    @(negedge clk);

    $display("AAD STREAMING TEST (12-byte AAD, one partial block)");
    key           = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
    nonce         = 96'h000000000001020304050607;
    aad_len_bytes = 64'd12;
    pt_len_bytes  = 64'd0;

    // AAD block: 12 valid bytes at the top, low 4 bytes are don't-care
    // (must be zeroed by the DUT's masking).
    aad_block = 128'h50515253c0c1c2c3c4c5c6c7_deadbeef;
    aad_valid = 1'b1;    // producer always has this block available

    @(negedge clk);
    start = 1'b1;
    @(negedge clk);
    start = 1'b0;

    // Run until the FSM leaves AAD and reaches S_TEXT_IN.
    wait_ctr = 0;
    while ((dut.ctrl_reg !== S_TEXT_IN) && (wait_ctr < 400))
      begin
        @(negedge clk);
        wait_ctr = wait_ctr + 1;
      end

    if (dut.ctrl_reg !== S_TEXT_IN)
      begin
        errors = errors + 1;
        $display("  [FAIL] never reached S_TEXT_IN (state=%0d)", dut.ctrl_reg);
      end
    else
      $display("  [PASS] reached S_TEXT_IN");

    if (feed_count == 1)
      $display("  [PASS] fed exactly 1 AAD block");
    else
      begin
        errors = errors + 1;
        $display("  [FAIL] fed %0d AAD blocks (expected 1)", feed_count);
      end

    if (last_fed_block === 128'h50515253c0c1c2c3c4c5c6c700000000)
      $display("  [PASS] zero-padded block = %h", last_fed_block);
    else
      begin
        errors = errors + 1;
        $display("  [FAIL] fed block = %h", last_fed_block);
        $display("         expected  = %h", 128'h50515253c0c1c2c3c4c5c6c700000000);
      end

    if (dut.aad_rem_reg == 64'd0)
      $display("  [PASS] aad_rem = 0");
    else
      begin
        errors = errors + 1;
        $display("  [FAIL] aad_rem = %0d", dut.aad_rem_reg);
      end

    // Dump poly accumulator for external congruence check.
    $display("  H_DUMP h4=%08x h3=%08x h2=%08x h1=%08x h0=%08x",
             dut.poly_inst.h_reg[4], dut.poly_inst.h_reg[3],
             dut.poly_inst.h_reg[2], dut.poly_inst.h_reg[1],
             dut.poly_inst.h_reg[0]);

    $display("----------------------------------------------------");
    if (errors == 0) $display("ALL SELF-CHECKS PASSED");
    else             $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  initial begin
    #200000;
    $display("TIMEOUT");
    $finish;
  end

endmodule // tb_aead_aad

`default_nettype wire
//======================================================================
// EOF tb_aead_aad.v
//======================================================================
