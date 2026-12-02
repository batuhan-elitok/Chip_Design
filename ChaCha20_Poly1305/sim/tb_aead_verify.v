//======================================================================
// tb_aead_verify.v
// ----------------
// Comprehensive verification suite for chacha20_poly1305_aead.
// Runs 10 scenarios and prints a clear PASS/FAIL summary. Set this as
// the simulation top and Run Behavioral Simulation - the Tcl console
// shows one line per test plus a final OVERALL verdict.
//
// Coverage: RFC 8439 2.8.2 encrypt/decrypt/tamper, empty plaintext,
// empty AAD+empty plaintext, exact 64-byte block, partial (63-byte)
// block, full 16-byte AAD, and streaming back-pressure (valid gaps) for
// both encrypt and decrypt.
//
// All expected values were produced by an RFC-verified Python reference.
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_verify;

  //--------------------------------------------------------------
  // DUT I/O
  //--------------------------------------------------------------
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

  localparam [255:0] KEY   = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
  localparam [95:0]  NONCE = 96'h070000004041424344454647;

  //--------------------------------------------------------------
  // Per-test vectors (set before each run)
  //--------------------------------------------------------------
  reg [127:0] aad_w [0:7];
  reg [127:0] in_w  [0:7];   // encrypt: plaintext ; decrypt: ciphertext
  reg [127:0] exp_w [0:7];   // encrypt: ciphertext ; decrypt: plaintext
  reg [127:0] got_w [0:7];

  integer     t_mode;        // 0=encrypt  1=decrypt-ok  2=decrypt-tamper
  reg [127:0] t_exptag;
  reg [127:0] t_tagin;
  reg         t_stall;       // 1 => insert valid gaps (back-pressure)

  wire [3:0]  naadw = (aad_len_bytes + 64'd15) >> 4;   // AAD words
  wire [3:0]  ninw  = (pt_len_bytes  + 64'd15) >> 4;   // data words

  integer     aad_idx, din_idx, out_idx;
  integer     passcnt, total;
  reg [127:0] cap_tag;
  reg         cap_tv, cap_auth;
  reg [3:0]   sc;            // free-running stall counter

  wire        feed_ok = (~t_stall) | sc[0];   // when stalling, feed every other cycle

  //--------------------------------------------------------------
  // Feed AAD / data words and capture dout (index reset on reset_n)
  //--------------------------------------------------------------
  always @*
    begin
      aad_valid = (aad_idx < naadw) & feed_ok;
      din_valid = (din_idx < ninw)  & feed_ok;
      aad_block = aad_w[aad_idx[2:0]];
      din_block = in_w[din_idx[2:0]];
    end

  always @(posedge clk)
    begin
      if (!reset_n)
        begin aad_idx <= 0; din_idx <= 0; out_idx <= 0; sc <= 0; end
      else
        begin
          sc <= sc + 4'd1;
          if (aad_ready && aad_valid && (aad_idx < naadw)) aad_idx <= aad_idx + 1;
          if (din_ready && din_valid && (din_idx < ninw )) din_idx <= din_idx + 1;
          if (dout_valid && (out_idx < 8))
            begin got_w[out_idx] <= dout_block; out_idx <= out_idx + 1; end
        end
    end

  //--------------------------------------------------------------
  // Run one operation to completion and check the result.
  //--------------------------------------------------------------
  task run;
    input integer tn;
    integer i, ok, guard;
    begin
      reset_n = 1'b0; repeat (3) @(negedge clk); reset_n = 1'b1; @(negedge clk);
      encdec = (t_mode == 0) ? 1'b1 : 1'b0;
      key = KEY; nonce = NONCE;
      tag_in = t_tagin;
      @(negedge clk); start = 1'b1; @(negedge clk); start = 1'b0;

      guard = 0;
      while (!done && (guard < 20000)) begin @(negedge clk); guard = guard + 1; end
      cap_tag = tag_out; cap_tv = tag_valid; cap_auth = auth_ok;
      @(negedge clk);

      ok = 1;
      // ---- data words (encrypt: CT, decrypt-ok: PT) ----
      if (t_mode == 0 || t_mode == 1)
        begin
          for (i = 0; i < ninw; i = i + 1)
            if (got_w[i] !== exp_w[i])
              begin
                ok = 0;
                $display("      [FAIL] word[%0d]  got=%h  exp=%h", i, got_w[i], exp_w[i]);
              end
          if (out_idx !== ninw)
            begin ok = 0; $display("      [FAIL] emitted %0d words, expected %0d", out_idx, ninw); end
          if (ok) $display("      data words : PASS  (%0d/%0d)", ninw, ninw);
        end
      // ---- tag / auth ----
      if (t_mode == 0)
        begin
          if (cap_tv && (cap_tag === t_exptag))
            $display("      tag        : PASS  %h", cap_tag);
          else
            begin ok = 0; $display("      [FAIL] tag got=%h valid=%b exp=%h", cap_tag, cap_tv, t_exptag); end
        end
      else if (t_mode == 1)
        begin
          if (cap_auth) $display("      auth_ok    : PASS  (=1, authenticated)");
          else begin ok = 0; $display("      [FAIL] auth_ok=0, expected 1"); end
        end
      else
        begin
          if (!cap_auth) $display("      auth_ok    : PASS  (=0, tampering detected)");
          else begin ok = 0; $display("      [FAIL] auth_ok=1, expected 0 (reject)"); end
        end

      if (ok) begin $display("   >>> TEST %0d : PASS", tn); passcnt = passcnt + 1; end
      else       $display("   >>> TEST %0d : *** FAIL ***", tn);
      total = total + 1;
    end
  endtask

  // Clear the vector arrays between tests.
  task clr;
    integer i;
    begin
      for (i = 0; i < 8; i = i + 1)
        begin aad_w[i]=0; in_w[i]=0; exp_w[i]=0; end
      t_stall = 1'b0; t_tagin = 128'h0; t_exptag = 128'h0;
    end
  endtask

  //--------------------------------------------------------------
  // Test program
  //--------------------------------------------------------------
  integer k;
  initial begin
    clk=0; reset_n=0; start=0; encdec=1;
    key=0; nonce=0; aad_len_bytes=0; pt_len_bytes=0;
    aad_valid=0; din_valid=0; tag_in=0; t_mode=0; t_stall=0;
    aad_idx=0; din_idx=0; out_idx=0; passcnt=0; total=0;
    for (k=0;k<8;k=k+1) begin aad_w[k]=0; in_w[k]=0; exp_w[k]=0; got_w[k]=0; end

    $display("");
    $display("############################################################");
    $display("#   ChaCha20-Poly1305 AEAD - VERIFICATION SUITE            #");
    $display("############################################################");

    //================= TEST 1 : RFC 2.8.2 ENCRYPT =================
    clr;
    aad_len_bytes=64'd12; pt_len_bytes=64'd114; t_mode=0;
    aad_w[0]=128'h50515253c0c1c2c3c4c5c6c700000000;
    in_w[0]=128'h4c616469657320616e642047656e746c; in_w[1]=128'h656d656e206f662074686520636c6173;
    in_w[2]=128'h73206f66202739393a20496620492063; in_w[3]=128'h6f756c64206f6666657220796f75206f;
    in_w[4]=128'h6e6c79206f6e652074697020666f7220; in_w[5]=128'h746865206675747572652c2073756e73;
    in_w[6]=128'h637265656e20776f756c642062652069; in_w[7]=128'h742e0000000000000000000000000000;
    exp_w[0]=128'hd31a8d34648e60db7b86afbc53ef7ec2; exp_w[1]=128'ha4aded51296e08fea9e2b5a736ee62d6;
    exp_w[2]=128'h3dbea45e8ca9671282fafb69da92728b; exp_w[3]=128'h1a71de0a9e060b2905d6a5b67ecd3b36;
    exp_w[4]=128'h92ddbd7f2d778b8c9803aee328091b58; exp_w[5]=128'hfab324e4fad675945585808b4831d7bc;
    exp_w[6]=128'h3ff4def08e4b7a9de576d26586cec64b; exp_w[7]=128'h61160000000000000000000000000000;
    t_exptag=128'h1ae10b594f09e26a7e902ecbd0600691;
    $display("\n TEST 1 : RFC 8439 2.8.2 ENCRYPT           (PT=114B, AAD=12B)");
    run(1);

    //================= TEST 2 : RFC 2.8.2 DECRYPT (ok) ===========
    clr;
    aad_len_bytes=64'd12; pt_len_bytes=64'd114; t_mode=1;
    aad_w[0]=128'h50515253c0c1c2c3c4c5c6c700000000;
    // input = ciphertext, expected = plaintext
    in_w[0]=128'hd31a8d34648e60db7b86afbc53ef7ec2; in_w[1]=128'ha4aded51296e08fea9e2b5a736ee62d6;
    in_w[2]=128'h3dbea45e8ca9671282fafb69da92728b; in_w[3]=128'h1a71de0a9e060b2905d6a5b67ecd3b36;
    in_w[4]=128'h92ddbd7f2d778b8c9803aee328091b58; in_w[5]=128'hfab324e4fad675945585808b4831d7bc;
    in_w[6]=128'h3ff4def08e4b7a9de576d26586cec64b; in_w[7]=128'h61160000000000000000000000000000;
    exp_w[0]=128'h4c616469657320616e642047656e746c; exp_w[1]=128'h656d656e206f662074686520636c6173;
    exp_w[2]=128'h73206f66202739393a20496620492063; exp_w[3]=128'h6f756c64206f6666657220796f75206f;
    exp_w[4]=128'h6e6c79206f6e652074697020666f7220; exp_w[5]=128'h746865206675747572652c2073756e73;
    exp_w[6]=128'h637265656e20776f756c642062652069; exp_w[7]=128'h742e0000000000000000000000000000;
    t_tagin=128'h1ae10b594f09e26a7e902ecbd0600691;
    $display("\n TEST 2 : RFC 8439 2.8.2 DECRYPT (good tag) (PT=114B, AAD=12B)");
    run(2);

    //================= TEST 3 : DECRYPT tamper (bad tag) =========
    clr;
    aad_len_bytes=64'd12; pt_len_bytes=64'd114; t_mode=2;
    aad_w[0]=128'h50515253c0c1c2c3c4c5c6c700000000;
    in_w[0]=128'hd31a8d34648e60db7b86afbc53ef7ec2; in_w[1]=128'ha4aded51296e08fea9e2b5a736ee62d6;
    in_w[2]=128'h3dbea45e8ca9671282fafb69da92728b; in_w[3]=128'h1a71de0a9e060b2905d6a5b67ecd3b36;
    in_w[4]=128'h92ddbd7f2d778b8c9803aee328091b58; in_w[5]=128'hfab324e4fad675945585808b4831d7bc;
    in_w[6]=128'h3ff4def08e4b7a9de576d26586cec64b; in_w[7]=128'h61160000000000000000000000000000;
    t_tagin=128'h1ae10b594f09e26a7e902ecbd0600690;   // last bit flipped
    $display("\n TEST 3 : DECRYPT with CORRUPTED tag        (must reject)");
    run(3);

    //================= TEST 4 : empty plaintext, 12B AAD =========
    clr;
    aad_len_bytes=64'd12; pt_len_bytes=64'd0; t_mode=0;
    aad_w[0]=128'h50515253c0c1c2c3c4c5c6c700000000;
    t_exptag=128'he622e5647a38d967a7ecbcb46c7f675c;
    $display("\n TEST 4 : ENCRYPT empty plaintext           (PT=0B, AAD=12B)");
    run(4);

    //================= TEST 5 : empty AAD + empty PT =============
    clr;
    aad_len_bytes=64'd0; pt_len_bytes=64'd0; t_mode=0;
    t_exptag=128'ha0784d7a4716f3feb4f64e7f4b39bf04;
    $display("\n TEST 5 : ENCRYPT empty AAD and empty PT    (PT=0B, AAD=0B)");
    run(5);

    //================= TEST 6 : exact 64-byte block =============
    clr;
    aad_len_bytes=64'd0; pt_len_bytes=64'd64; t_mode=0;
    in_w[0]=128'h000102030405060708090a0b0c0d0e0f; in_w[1]=128'h101112131415161718191a1b1c1d1e1f;
    in_w[2]=128'h202122232425262728292a2b2c2d2e2f; in_w[3]=128'h303132333435363738393a3b3c3d3e3f;
    exp_w[0]=128'h9f7aeb5e05f846bd1deb85f03a8c04a1; exp_w[1]=128'hd1d19a2c1d1478c9c593ca9c499f1dba;
    exp_w[2]=128'h6ebfe91b88ab780c90f39824d6f67cc7; exp_w[3]=128'h4535805d8a5c5b78589dbff42d852566;
    t_exptag=128'hd30306a99c3f066fd64b5d0622fb0fe5;
    $display("\n TEST 6 : ENCRYPT exact 64-byte block       (PT=64B, AAD=0B)");
    run(6);

    //================= TEST 7 : 63-byte (partial last) ==========
    clr;
    aad_len_bytes=64'd0; pt_len_bytes=64'd63; t_mode=0;
    in_w[0]=128'h000102030405060708090a0b0c0d0e0f; in_w[1]=128'h101112131415161718191a1b1c1d1e1f;
    in_w[2]=128'h202122232425262728292a2b2c2d2e2f; in_w[3]=128'h303132333435363738393a3b3c3d3e00;
    exp_w[0]=128'h9f7aeb5e05f846bd1deb85f03a8c04a1; exp_w[1]=128'hd1d19a2c1d1478c9c593ca9c499f1dba;
    exp_w[2]=128'h6ebfe91b88ab780c90f39824d6f67cc7; exp_w[3]=128'h4535805d8a5c5b78589dbff42d852500;
    t_exptag=128'h239ad1703171ac732de465caecd07f39;
    $display("\n TEST 7 : ENCRYPT 63-byte partial block     (PT=63B, AAD=0B)");
    run(7);

    //================= TEST 8 : full 16-byte AAD, 32B PT ========
    clr;
    aad_len_bytes=64'd16; pt_len_bytes=64'd32; t_mode=0;
    aad_w[0]=128'h000102030405060708090a0b0c0d0e0f;
    in_w[0]=128'h000102030405060708090a0b0c0d0e0f; in_w[1]=128'h101112131415161718191a1b1c1d1e1f;
    exp_w[0]=128'h9f7aeb5e05f846bd1deb85f03a8c04a1; exp_w[1]=128'hd1d19a2c1d1478c9c593ca9c499f1dba;
    t_exptag=128'h8a15b812fd714f338e81884ab36ae2f1;
    $display("\n TEST 8 : ENCRYPT full 16B AAD              (PT=32B, AAD=16B)");
    run(8);

    //================= TEST 9 : RFC encrypt w/ BACK-PRESSURE =====
    clr;
    aad_len_bytes=64'd12; pt_len_bytes=64'd114; t_mode=0; t_stall=1'b1;
    aad_w[0]=128'h50515253c0c1c2c3c4c5c6c700000000;
    in_w[0]=128'h4c616469657320616e642047656e746c; in_w[1]=128'h656d656e206f662074686520636c6173;
    in_w[2]=128'h73206f66202739393a20496620492063; in_w[3]=128'h6f756c64206f6666657220796f75206f;
    in_w[4]=128'h6e6c79206f6e652074697020666f7220; in_w[5]=128'h746865206675747572652c2073756e73;
    in_w[6]=128'h637265656e20776f756c642062652069; in_w[7]=128'h742e0000000000000000000000000000;
    exp_w[0]=128'hd31a8d34648e60db7b86afbc53ef7ec2; exp_w[1]=128'ha4aded51296e08fea9e2b5a736ee62d6;
    exp_w[2]=128'h3dbea45e8ca9671282fafb69da92728b; exp_w[3]=128'h1a71de0a9e060b2905d6a5b67ecd3b36;
    exp_w[4]=128'h92ddbd7f2d778b8c9803aee328091b58; exp_w[5]=128'hfab324e4fad675945585808b4831d7bc;
    exp_w[6]=128'h3ff4def08e4b7a9de576d26586cec64b; exp_w[7]=128'h61160000000000000000000000000000;
    t_exptag=128'h1ae10b594f09e26a7e902ecbd0600691;
    $display("\n TEST 9 : ENCRYPT with BACK-PRESSURE        (valid gaps on din/aad)");
    run(9);

    //================= TEST 10 : decrypt w/ BACK-PRESSURE ========
    clr;
    aad_len_bytes=64'd0; pt_len_bytes=64'd64; t_mode=1; t_stall=1'b1;
    in_w[0]=128'h9f7aeb5e05f846bd1deb85f03a8c04a1; in_w[1]=128'hd1d19a2c1d1478c9c593ca9c499f1dba;
    in_w[2]=128'h6ebfe91b88ab780c90f39824d6f67cc7; in_w[3]=128'h4535805d8a5c5b78589dbff42d852566;
    exp_w[0]=128'h000102030405060708090a0b0c0d0e0f; exp_w[1]=128'h101112131415161718191a1b1c1d1e1f;
    exp_w[2]=128'h202122232425262728292a2b2c2d2e2f; exp_w[3]=128'h303132333435363738393a3b3c3d3e3f;
    t_tagin=128'hd30306a99c3f066fd64b5d0622fb0fe5;
    $display("\n TEST 10: DECRYPT with BACK-PRESSURE        (PT=64B, valid gaps)");
    run(10);

    //================= SUMMARY =================
    $display("");
    $display("############################################################");
    if (passcnt == total)
      $display("#   OVERALL: %0d / %0d TESTS PASSED   -->  *** ALL PASSED ***", passcnt, total);
    else
      $display("#   OVERALL: %0d / %0d PASSED   -->  !!! %0d FAILED (see [FAIL]) !!!",
               passcnt, total, total - passcnt);
    $display("############################################################");
    $display("");
    $finish;
  end

  initial begin #5000000; $display("TIMEOUT - simulation ran too long"); $finish; end

endmodule

`default_nettype wire
