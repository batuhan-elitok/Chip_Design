//======================================================================
// tb_aead_aad2.v
// --------------
// Tests multi-block AAD (20 bytes = one full 16-byte
// block + one 4-byte partial block). Confirms the S_AAD/S_AAD_WAIT loop
// iterates correctly and the aad_rem counter crosses the 16->4->0
// boundary. Dumps h for an external congruence check.
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_aad2;

  reg          clk, reset_n, start, encdec;
  reg  [255:0] key;
  reg  [95:0]  nonce;
  reg  [63:0]  aad_len_bytes, pt_len_bytes;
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
  wire         tag_valid, busy, done, auth_ok;

  integer errors = 0;
  localparam S_AAD     = 4'd5;
  localparam S_TEXT_IN = 4'd7;

  chacha20_poly1305_aead dut (
    .clk(clk), .reset_n(reset_n), .start(start), .encdec(encdec),
    .key(key), .nonce(nonce),
    .aad_len_bytes(aad_len_bytes), .pt_len_bytes(pt_len_bytes),
    .aad_valid(aad_valid), .aad_block(aad_block), .aad_ready(aad_ready),
    .din_valid(din_valid), .din_block(din_block), .din_ready(din_ready),
    .dout_block(dout_block), .dout_valid(dout_valid),
    .tag_in(tag_in), .tag_out(tag_out), .tag_valid(tag_valid),
    .busy(busy), .done(done), .auth_ok(auth_ok)
  );

  always #5 clk = ~clk;

  // Two AAD blocks. Second is a 4-byte partial (low 12 bytes don't-care).
  localparam [127:0] BLK0 = 128'h000102030405060708090a0b0c0d0e0f;
  localparam [127:0] BLK1 = 128'h10111213_deadbeef_deadbeef_deadbeef;

  integer feed_count;

  // Present the block matching the current feed index.
  always @*
    begin
      case (feed_count)
        0:       aad_block = BLK0;
        default: aad_block = BLK1;
      endcase
    end

  always @(posedge clk)
    if ((dut.ctrl_reg == S_AAD) && dut.poly_next)
      feed_count = feed_count + 1;

  integer wait_ctr;

  initial begin
    clk = 0; reset_n = 0; start = 0; encdec = 1;
    key = 0; nonce = 0; aad_len_bytes = 0; pt_len_bytes = 0;
    aad_valid = 0; din_valid = 0; din_block = 0; tag_in = 0;
    feed_count = 0;

    repeat (4) @(negedge clk);
    reset_n = 1;
    @(negedge clk);

    $display("AAD MULTI-BLOCK TEST (20 bytes = 16 + 4)");
    key           = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
    nonce         = 96'h000000000001020304050607;
    aad_len_bytes = 64'd20;
    pt_len_bytes  = 64'd0;
    aad_valid     = 1'b1;

    @(negedge clk); start = 1; @(negedge clk); start = 0;

    wait_ctr = 0;
    while ((dut.ctrl_reg !== S_TEXT_IN) && (wait_ctr < 600))
      begin @(negedge clk); wait_ctr = wait_ctr + 1; end

    if (dut.ctrl_reg === S_TEXT_IN) $display("  [PASS] reached S_TEXT_IN");
    else begin errors=errors+1; $display("  [FAIL] stuck state=%0d", dut.ctrl_reg); end

    if (feed_count == 2) $display("  [PASS] fed exactly 2 AAD blocks");
    else begin errors=errors+1; $display("  [FAIL] fed %0d blocks (exp 2)", feed_count); end

    if (dut.aad_rem_reg == 64'd0) $display("  [PASS] aad_rem = 0");
    else begin errors=errors+1; $display("  [FAIL] aad_rem = %0d", dut.aad_rem_reg); end

    $display("  H_DUMP h4=%08x h3=%08x h2=%08x h1=%08x h0=%08x",
             dut.poly_inst.h_reg[4], dut.poly_inst.h_reg[3],
             dut.poly_inst.h_reg[2], dut.poly_inst.h_reg[1],
             dut.poly_inst.h_reg[0]);

    $display("----------------------------------------------------");
    if (errors == 0) $display("ALL SELF-CHECKS PASSED");
    else             $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  initial begin #300000; $display("TIMEOUT"); $finish; end

endmodule

`default_nettype wire
