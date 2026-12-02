//======================================================================
// tb_aead_rfc.v
// -------------
// Full ChaCha20-Poly1305 AEAD test against the RFC 8439
// section 2.8.2 test vector ("Ladies and Gentlemen ...").
//   key/nonce/AAD(12B)/plaintext(114B) -> ciphertext + tag.
//   expected tag = 1ae10b594f09e26a7e902ecbd0600691
//
// Three scenarios:
//   1) ENCRYPT      : ciphertext + tag_out match the reference.
//   2) DECRYPT (ok) : plaintext recovered, auth_ok = 1 (correct tag_in).
//   3) DECRYPT (bad): auth_ok = 0 (corrupted tag_in).
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_rfc;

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

  localparam [127:0] TAG = 128'h1ae10b594f09e26a7e902ecbd0600691;

  reg [127:0] pt_words [0:7];
  reg [127:0] ct_words [0:7];
  reg [127:0] got      [0:7];

  reg         feed_ct;       // 0=feed plaintext, 1=feed ciphertext
  integer     aad_idx, din_idx, out_idx, i, t;

  // Outputs captured at the `done` pulse (tag_valid/auth are only asserted
  // while the FSM is in its closing states, and cleared back in IDLE).
  reg [127:0] cap_tag;
  reg         cap_tagvalid;
  reg         cap_auth;

  // Input word selection. (aad_block is a single constant word set in the
  // initial block; din_block tracks the current feed index.)
  always @*
    begin
      if (feed_ct) din_block = (din_idx < 8) ? ct_words[din_idx] : 128'h0;
      else         din_block = (din_idx < 8) ? pt_words[din_idx] : 128'h0;
    end

  // Feed indices and dout capture (reset-clearable).
  always @(posedge clk)
    begin
      if (!reset_n)
        begin aad_idx<=0; din_idx<=0; out_idx<=0; end
      else
        begin
          if (aad_ready && aad_valid && (aad_idx < 1)) aad_idx <= aad_idx + 1;
          if (din_ready && din_valid && (din_idx < 8)) din_idx <= din_idx + 1;
          if (dout_valid && (out_idx < 8))
            begin got[out_idx] <= dout_block; out_idx <= out_idx + 1; end
        end
    end

  // Run one AEAD operation to completion.
  task run_op;
    input        do_enc;
    input [127:0] use_tag_in;
    input        feedct;
    integer      guard;
    begin
      // reset (also clears feed indices and capture)
      reset_n = 1'b0;
      repeat (3) @(negedge clk);
      reset_n = 1'b1;
      @(negedge clk);

      encdec        = do_enc;
      feed_ct       = feedct;
      tag_in        = use_tag_in;
      key           = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
      nonce         = 96'h070000004041424344454647;
      aad_len_bytes = 64'd12;
      pt_len_bytes  = 64'd114;
      aad_valid     = 1'b1;
      din_valid     = 1'b1;

      @(negedge clk); start = 1'b1; @(negedge clk); start = 1'b0;

      guard = 0;
      while (!done && (guard < 3000)) begin @(negedge clk); guard = guard + 1; end
      // Sample the closing-phase outputs while `done` is still asserted.
      cap_tag      = tag_out;
      cap_tagvalid = tag_valid;
      cap_auth     = auth_ok;
      @(negedge clk);   // settle
    end
  endtask

  initial begin
    clk=0; reset_n=0; start=0; encdec=1;
    key=0; nonce=0; aad_len_bytes=0; pt_len_bytes=0;
    aad_valid=0; din_valid=0; tag_in=0; feed_ct=0;
    aad_block = 128'h50515253c0c1c2c3c4c5c6c700000000;   // single 12-byte AAD word

    pt_words[0]=128'h4c616469657320616e642047656e746c;
    pt_words[1]=128'h656d656e206f662074686520636c6173;
    pt_words[2]=128'h73206f66202739393a20496620492063;
    pt_words[3]=128'h6f756c64206f6666657220796f75206f;
    pt_words[4]=128'h6e6c79206f6e652074697020666f7220;
    pt_words[5]=128'h746865206675747572652c2073756e73;
    pt_words[6]=128'h637265656e20776f756c642062652069;
    pt_words[7]=128'h742e0000000000000000000000000000;

    ct_words[0]=128'hd31a8d34648e60db7b86afbc53ef7ec2;
    ct_words[1]=128'ha4aded51296e08fea9e2b5a736ee62d6;
    ct_words[2]=128'h3dbea45e8ca9671282fafb69da92728b;
    ct_words[3]=128'h1a71de0a9e060b2905d6a5b67ecd3b36;
    ct_words[4]=128'h92ddbd7f2d778b8c9803aee328091b58;
    ct_words[5]=128'hfab324e4fad675945585808b4831d7bc;
    ct_words[6]=128'h3ff4def08e4b7a9de576d26586cec64b;
    ct_words[7]=128'h61160000000000000000000000000000;

    //================= 1) ENCRYPT =================
    $display("=== 1) ENCRYPT (RFC 8439 2.8.2) ===");
    run_op(1'b1, 128'h0, 1'b0);
    if (out_idx==8) $display("  [PASS] 8 ciphertext words");
    else begin errors=errors+1; $display("  [FAIL] %0d words", out_idx); end
    for (i=0;i<8;i=i+1)
      if (got[i]!==ct_words[i]) begin errors=errors+1;
        $display("  [FAIL] ct[%0d] got=%h exp=%h",i,got[i],ct_words[i]); end
    if (errors==0) $display("  [PASS] ciphertext matches reference");
    if (cap_tagvalid && (cap_tag===TAG)) $display("  [PASS] tag = %h", cap_tag);
    else begin errors=errors+1; $display("  [FAIL] tag got=%h valid=%b exp=%h",cap_tag,cap_tagvalid,TAG); end

    //================= 2) DECRYPT (correct tag) =================
    $display("=== 2) DECRYPT, correct tag ===");
    t = errors;
    run_op(1'b0, TAG, 1'b1);
    if (out_idx==8) $display("  [PASS] 8 plaintext words");
    else begin errors=errors+1; $display("  [FAIL] %0d words", out_idx); end
    for (i=0;i<8;i=i+1)
      if (got[i]!==pt_words[i]) begin errors=errors+1;
        $display("  [FAIL] pt[%0d] got=%h exp=%h",i,got[i],pt_words[i]); end
    if (cap_auth) $display("  [PASS] auth_ok = 1");
    else begin errors=errors+1; $display("  [FAIL] auth_ok = 0 (expected 1)"); end
    if (errors==t) $display("  [PASS] plaintext recovered + authenticated");

    //================= 3) DECRYPT (corrupted tag) =================
    $display("=== 3) DECRYPT, corrupted tag ===");
    run_op(1'b0, TAG ^ 128'h1, 1'b1);
    if (!cap_auth) $display("  [PASS] auth_ok = 0 (tampering detected)");
    else begin errors=errors+1; $display("  [FAIL] auth_ok = 1 (should reject)"); end

    $display("====================================================");
    if (errors==0) $display("ALL AEAD TESTS PASSED");
    else           $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  initial begin #2000000; $display("TIMEOUT"); $finish; end

endmodule

`default_nettype wire
