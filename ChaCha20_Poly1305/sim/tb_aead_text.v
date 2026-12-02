//======================================================================
// tb_aead_text.v
// --------------
// Tests the message (S_TEXT) datapath, including the 512<->128
// granularity bridge and partial-block handling.
//
// Encrypts a 100-byte plaintext (= one full 64-byte block + a 36-byte
// block = 16+16+4) with the RFC 8439 2.6.2 key/nonce. No AAD.
//
// Checks:
//   * exactly 7 ciphertext words emitted on dout,
//   * each dout word matches the reference ChaCha20 ciphertext (last
//     word zero-padded to 4 valid bytes),
//   * FSM advances to S_LEN.
// Dumps the poly accumulator for an external congruence check
// (expected acc % p = 0x333f95f88a55078c4dd84aa3bc87a65bd).
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_text;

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
  localparam S_LEN = 5'd12;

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

  // Plaintext words (feed order) and expected ciphertext words.
  reg [127:0] pt_words  [0:6];
  reg [127:0] exp_ct    [0:6];
  reg [127:0] got_ct    [0:6];

  integer feed_idx, out_idx, i;

  // Present the current plaintext word.
  always @*
    begin
      if (feed_idx < 7) din_block = pt_words[feed_idx];
      else              din_block = 128'h0;
    end

  always @(posedge clk)
    begin
      if (din_ready && din_valid && (feed_idx < 7))
        feed_idx = feed_idx + 1;
      if (dout_valid && (out_idx < 7))
        begin
          got_ct[out_idx] = dout_block;
          out_idx = out_idx + 1;
        end
    end

  integer wait_ctr;

  initial begin
    pt_words[0]=128'h000102030405060708090a0b0c0d0e0f;
    pt_words[1]=128'h101112131415161718191a1b1c1d1e1f;
    pt_words[2]=128'h202122232425262728292a2b2c2d2e2f;
    pt_words[3]=128'h303132333435363738393a3b3c3d3e3f;
    pt_words[4]=128'h404142434445464748494a4b4c4d4e4f;
    pt_words[5]=128'h505152535455565758595a5b5c5d5e5f;
    pt_words[6]=128'h60616263000000000000000000000000;

    exp_ct[0]=128'h082309f2a10672547fe22e52bed82663;
    exp_ct[1]=128'h6b0c260a1fb08e53bd676af4fb424dc9;
    exp_ct[2]=128'h0cacbc37ba60214c91b11a972b28181e;
    exp_ct[3]=128'h05a0eeaea745b93a4b8d37bc2193be07;
    exp_ct[4]=128'h44976333940548b08e2b7a9d712b8b23;
    exp_ct[5]=128'ha1cf4236724274f2dc7f5ad5ce9e41b6;
    exp_ct[6]=128'hce4d86b9000000000000000000000000;

    clk=0; reset_n=0; start=0; encdec=1;
    key=0; nonce=0; aad_len_bytes=0; pt_len_bytes=0;
    aad_valid=0; aad_block=0; din_valid=0; tag_in=0;
    feed_idx=0; out_idx=0;

    repeat (4) @(negedge clk);
    reset_n=1;
    @(negedge clk);

    $display("TEXT DATAPATH TEST (encrypt 100 bytes, no AAD)");
    key           = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
    nonce         = 96'h000000000001020304050607;
    aad_len_bytes = 64'd0;
    pt_len_bytes  = 64'd100;
    din_valid     = 1'b1;    // producer always has the next word ready

    @(negedge clk); start=1; @(negedge clk); start=0;

    wait_ctr=0;
    while ((dut.ctrl_reg !== S_LEN) && (wait_ctr < 1500))
      begin @(negedge clk); wait_ctr=wait_ctr+1; end

    if (dut.ctrl_reg === S_LEN) $display("  [PASS] reached S_LEN");
    else begin errors=errors+1; $display("  [FAIL] stuck state=%0d", dut.ctrl_reg); end

    if (out_idx == 7) $display("  [PASS] emitted 7 ciphertext words");
    else begin errors=errors+1; $display("  [FAIL] emitted %0d words (exp 7)", out_idx); end

    for (i=0; i<7; i=i+1)
      begin
        if (got_ct[i] === exp_ct[i])
          $display("  [PASS] ct[%0d] = %h", i, got_ct[i]);
        else
          begin
            errors=errors+1;
            $display("  [FAIL] ct[%0d]", i);
            $display("         got = %h", got_ct[i]);
            $display("         exp = %h", exp_ct[i]);
          end
      end

    $display("  H_DUMP h4=%08x h3=%08x h2=%08x h1=%08x h0=%08x",
             dut.poly_inst.h_reg[4], dut.poly_inst.h_reg[3],
             dut.poly_inst.h_reg[2], dut.poly_inst.h_reg[1],
             dut.poly_inst.h_reg[0]);

    $display("----------------------------------------------------");
    if (errors==0) $display("ALL SELF-CHECKS PASSED");
    else           $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  initial begin #400000; $display("TIMEOUT"); $finish; end

endmodule

`default_nettype wire
