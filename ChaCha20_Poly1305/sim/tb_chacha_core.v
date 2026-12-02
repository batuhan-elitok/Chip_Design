//======================================================================
// tb_chacha_core.v
// ----------------
// Standalone testbench for the RFC 8439 modified chacha_core.
//
// Verifies the two things the AEAD design depends on:
//   TEST 1 - RFC 8439 section 2.6.2 : counter = 0 keystream block.
//            The first 32 bytes become the Poly1305 one-time key and
//            verify the key-generation path and byte order.
//   TEST 2 - RFC 8439 section 2.3.2 : counter = 1 keystream block.
//            Verifies the ChaCha20 block function and nonce mapping.
//
// data_in is driven to 0 so data_out == raw keystream.
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_chacha_core;

  //--------------------------------------------------------------
  // DUT signals
  //--------------------------------------------------------------
  reg           clk;
  reg           reset_n;
  reg           init;
  reg           next;
  reg  [255:0]  key;
  reg           keylen;
  reg  [95:0]   nonce;
  reg  [31:0]   counter;
  reg  [4:0]    rounds;
  reg  [511:0]  data_in;
  wire          ready;
  wire [511:0]  data_out;
  wire          data_out_valid;

  integer       errors = 0;

  //--------------------------------------------------------------
  // DUT
  //--------------------------------------------------------------
  chacha_core dut (
    .clk(clk), .reset_n(reset_n),
    .init(init), .next(next),
    .key(key), .keylen(keylen),
    .nonce(nonce), .counter(counter),
    .rounds(rounds),
    .data_in(data_in),
    .ready(ready),
    .data_out(data_out), .data_out_valid(data_out_valid)
  );

  //--------------------------------------------------------------
  // 100 MHz clock
  //--------------------------------------------------------------
  always #5 clk = ~clk;

  //--------------------------------------------------------------
  // Helper: pulse init for one block and wait until ready again.
  //--------------------------------------------------------------
  task run_block;
    begin
      @(negedge clk);
      init = 1'b1;
      @(negedge clk);
      init = 1'b0;
      // Wait for the core to finish (ready goes low then high, valid set).
      wait (data_out_valid == 1'b1);
      @(negedge clk);
    end
  endtask

  // Pulse an active-low reset so each vector starts from a clean state.
  task do_reset;
    begin
      @(negedge clk);
      reset_n = 1'b0;
      repeat (3) @(negedge clk);
      reset_n = 1'b1;
      @(negedge clk);
    end
  endtask

  //--------------------------------------------------------------
  // Helper: compare data_out (or a slice) against expected.
  //--------------------------------------------------------------
  task check512;
    input [511:0] got;
    input [511:0] exp;
    input [127:0] label; // short ascii tag
    begin
      if (got === exp)
        $display("  [PASS] %0s", label);
      else begin
        errors = errors + 1;
        $display("  [FAIL] %0s", label);
        $display("         got = %h", got);
        $display("         exp = %h", exp);
      end
    end
  endtask

  //--------------------------------------------------------------
  // Stimulus
  //--------------------------------------------------------------
  initial begin
    clk     = 1'b0;
    reset_n = 1'b0;
    init    = 1'b0;
    next    = 1'b0;
    keylen  = 1'b1;          // 256-bit key
    rounds  = 5'd20;         // ChaCha20
    data_in = 512'h0;        // keystream comes out directly
    key     = 256'h0;
    nonce   = 96'h0;
    counter = 32'h0;

    repeat (4) @(negedge clk);
    reset_n = 1'b1;
    @(negedge clk);

    //----------------------------------------------------------
    // TEST 1 - RFC 8439 2.6.2  (Poly1305 key generation, counter=0)
    //   key   = 80 81 82 ... 9f
    //   nonce = 00 00 00 00 00 01 02 03 04 05 06 07
    //   first 32 bytes of block = one-time key
    //----------------------------------------------------------
    $display("TEST 1: RFC 8439 2.6.2  (counter=0 poly key gen)");
    key     = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
    nonce   = 96'h000000000001020304050607;
    counter = 32'd0;
    run_block;
    // Expected one-time key (first 32 bytes) sits in data_out[511:256].
    check512({data_out[511:256], 256'h0},
             {256'h8ad5a08b905f81cc815040274ab29471a833b637e3fd0da508dbb8e2fdd1a646, 256'h0},
             "poly one-time key [first 32 bytes]");

    //----------------------------------------------------------
    // TEST 2 - RFC 8439 2.3.2  (block function, counter=1)
    //   key     = 00 01 02 ... 1f
    //   nonce   = 00 00 00 09 00 00 00 4a 00 00 00 00
    //   counter = 1
    //----------------------------------------------------------
    $display("TEST 2: RFC 8439 2.3.2  (counter=1 block function)");
    do_reset;
    key     = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
    nonce   = 96'h000000090000004a00000000;
    counter = 32'd1;
    run_block;
    check512(data_out,
             512'h10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4ed2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e,
             "full 512-bit keystream block");

    //----------------------------------------------------------
    $display("----------------------------------------------------");
    if (errors == 0)
      $display("ALL TESTS PASSED");
    else
      $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  //--------------------------------------------------------------
  // Safety timeout
  //--------------------------------------------------------------
  initial begin
    #100000;
    $display("TIMEOUT - core never asserted data_out_valid");
    $finish;
  end

endmodule // tb_chacha_core

`default_nettype wire
//======================================================================
// EOF tb_chacha_core.v
//======================================================================
