//======================================================================
// tb_poly1305_core.v
// ------------------
// Standalone testbench for poly1305_core against the RFC 8439 section
// 2.5.2 MAC test vector ("Cryptographic Forum Research Group").
//
// This exercises the *standalone* Poly1305 MAC, so the last (partial)
// block legitimately uses the core's partial-block mode (blocklen=2).
// Note: the AEAD top-level will NOT use partial mode - it zero-pads to
// full 16-byte blocks (blocklen=16). That is a separate concern.
//
// Port byte layout (verified with a Python poly1305 reference):
//   key   : byte0 at key[255:248]     (MSB-first)
//   block : byte0 at block[127:120]   (MSB-first, right zero-padded)
//   mac   : byte0 at mac[127:120]     (MSB-first) -> tag bytes in order
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_poly1305_core;

  reg           clk;
  reg           reset_n;
  reg           init;
  reg           next;
  reg           finish;
  reg  [255:0]  key;
  reg  [127:0]  block;
  reg  [4:0]    blocklen;
  wire          ready;
  wire [127:0]  mac;

  integer errors = 0;

  poly1305_core dut (
    .clk(clk), .reset_n(reset_n),
    .init(init), .next(next), .finish(finish),
    .ready(ready),
    .key(key),
    .block(block), .blocklen(blocklen),
    .mac(mac)
  );

  always #5 clk = ~clk;

  //--------------------------------------------------------------
  // Drive one control op (init / next / finish) and wait until the
  // core returns to ready. Controls are sampled in CTRL_IDLE.
  //--------------------------------------------------------------
  task poly_op;
    input do_init;
    input do_next;
    input do_finish;
    begin
      @(negedge clk);
      init = do_init; next = do_next; finish = do_finish;
      @(negedge clk);
      init = 1'b0; next = 1'b0; finish = 1'b0;
      wait (ready == 1'b0);   // core became busy
      wait (ready == 1'b1);   // core done
      @(negedge clk);
    end
  endtask

  initial begin
    clk = 1'b0; reset_n = 1'b0;
    init = 0; next = 0; finish = 0;
    key = 256'h0; block = 128'h0; blocklen = 5'd0;

    repeat (4) @(negedge clk);
    reset_n = 1'b1;
    @(negedge clk);

    $display("RFC 8439 2.5.2 : Poly1305 MAC");
    key = 256'h85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b;

    // init: load r (clamped) and s, clear accumulator
    poly_op(1'b1, 1'b0, 1'b0);

    // block 0 : "Cryptographic Fo" (full 16 bytes)
    block = 128'h43727970746f6772617068696320466f; blocklen = 5'd16;
    poly_op(1'b0, 1'b1, 1'b0);

    // block 1 : "rum Research Gro" (full 16 bytes)
    block = 128'h72756d2052657365617263682047726f; blocklen = 5'd16;
    poly_op(1'b0, 1'b1, 1'b0);

    // block 2 : "up" (partial, 2 bytes)
    block = 128'h75700000000000000000000000000000; blocklen = 5'd2;
    poly_op(1'b0, 1'b1, 1'b0);

    // finish: mac = (h mod p) + s
    poly_op(1'b0, 1'b0, 1'b1);

    if (mac === 128'ha8061dc1305136c6c22b8baf0c0127a9) begin
      $display("  [PASS] tag = %h", mac);
    end else begin
      errors = errors + 1;
      $display("  [FAIL]");
      $display("         got = %h", mac);
      $display("         exp = %h", 128'ha8061dc1305136c6c22b8baf0c0127a9);
    end

    $display("----------------------------------------------------");
    if (errors == 0) $display("ALL TESTS PASSED");
    else             $display("%0d CHECK(S) FAILED", errors);
    $finish;
  end

  initial begin
    #200000;
    $display("TIMEOUT - core stuck");
    $finish;
  end

endmodule // tb_poly1305_core

`default_nettype wire
//======================================================================
// EOF tb_poly1305_core.v
//======================================================================
