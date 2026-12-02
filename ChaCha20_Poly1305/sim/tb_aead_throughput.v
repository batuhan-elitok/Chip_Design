//======================================================================
// tb_aead_throughput.v
// --------------------
// Measures clock cycles from `start` to `done` for a few message sizes
// (encrypt, no AAD) so we can derive throughput: a fixed setup/closing
// overhead plus a per-64-byte-block cost.
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module tb_aead_throughput;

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

  always #5 clk = ~clk;   // 100 MHz

  integer cyc;

  task measure;
    input [63:0] nbytes;
    begin
      reset_n=0; repeat(3) @(negedge clk); reset_n=1; @(negedge clk);
      encdec=1; key=256'h1; nonce=96'h1;
      aad_len_bytes=0; pt_len_bytes=nbytes;
      aad_valid=0; din_valid=1; din_block=128'h0; tag_in=0;
      @(negedge clk); start=1; @(negedge clk); start=0;
      cyc=0;
      while (!done && cyc<200000) begin @(negedge clk); cyc=cyc+1; end
      $display("  pt=%0d bytes  ->  %0d cycles   (%0d.%02d cyc/byte)",
               nbytes, cyc, cyc/nbytes, ((cyc*100)/nbytes)%100);
    end
  endtask

  initial begin
    clk=0; reset_n=0; start=0; encdec=1;
    key=0; nonce=0; aad_len_bytes=0; pt_len_bytes=0;
    aad_valid=0; din_valid=0; din_block=0; tag_in=0;

    $display("THROUGHPUT MEASUREMENT (encrypt, no AAD, 100 MHz)");
    measure(64);      // 1  x 512-bit block
    measure(256);     // 4  blocks
    measure(1024);    // 16 blocks
    measure(4096);    // 64 blocks
    $finish;
  end

  initial begin #50000000; $display("TIMEOUT"); $finish; end

endmodule

`default_nettype wire
