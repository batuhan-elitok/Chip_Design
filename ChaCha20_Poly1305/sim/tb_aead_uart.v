//======================================================================
//
// tb_aead_uart.v
// --------------
// Testbench for the bitstream wrapper aead_uart_top. Drives the serial
// request frame in, reads the response frame out, and checks both
// against the RFC 8439 section 2.8.2 vector.
//
//   Test 1: encrypt -> expect the RFC ciphertext + tag, tag_valid set.
//   Test 2: decrypt with the correct tag -> plaintext back, auth_ok set.
//   Test 3: decrypt with a corrupted tag -> auth_ok clear.
//   Test 4: oversized request -> rejected (status bit7), and the next
//           frame is still parsed correctly.
//
// The UART is run at 4 clocks per bit so the simulation stays short.
//
//======================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_aead_uart;

  localparam integer CPB = 4;          // clocks per UART bit in this tb

  reg         clk = 1'b0;
  reg         btnC = 1'b1;
  reg         rx_line = 1'b1;
  wire        tx_line;
  wire [15:0] led;

  integer     errors = 0;

  always #5 clk = ~clk;                // 100 MHz

  aead_uart_top #(
    .CLK_HZ(100_000_000),
    .BAUD(25_000_000),                 // -> CLKS_PER_BIT = 4
    .MAX_AAD_BYTES(256),
    .MAX_DAT_BYTES(1024)
  ) dut (
    .clk(clk),
    .btnC(btnC),
    .RsRx(rx_line),
    .RsTx(tx_line),
    .led(led)
  );


  //----------------------------------------------------------------
  // RFC 8439 section 2.8.2 vector.
  //----------------------------------------------------------------
  localparam [255:0] KEY   = 256'h808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f;
  localparam [95:0]  NONCE = 96'h070000004041424344454647;
  localparam [127:0] AADW  = 128'h50515253c0c1c2c3c4c5c6c700000000;
  localparam [127:0] TAG   = 128'h1ae10b594f09e26a7e902ecbd0600691;
  localparam integer AADLEN = 12;
  localparam integer PTLEN  = 114;

  reg [127:0] pt_words [0:7];
  reg [127:0] ct_words [0:7];

  // Response capture.
  reg [7:0]   rsp [0:255];


  //----------------------------------------------------------------
  // Serial byte transmit (8N1) into the DUT.
  //----------------------------------------------------------------
  task uart_send;
    input [7:0] b;
    integer i, j;
    begin
      rx_line = 1'b0;                                   // start bit
      for (j = 0; j < CPB; j = j + 1) @(posedge clk);
      for (i = 0; i < 8; i = i + 1)
        begin
          rx_line = b[i];                               // LSB first
          for (j = 0; j < CPB; j = j + 1) @(posedge clk);
        end
      rx_line = 1'b1;                                   // stop bit
      for (j = 0; j < CPB; j = j + 1) @(posedge clk);
    end
  endtask

  //----------------------------------------------------------------
  // Serial byte receive (8N1) from the DUT.
  //----------------------------------------------------------------
  task uart_recv;
    output [7:0] b;
    integer i, j;
    begin
      @(negedge tx_line);                               // start bit edge
      for (j = 0; j < (CPB + CPB/2); j = j + 1) @(posedge clk);
      for (i = 0; i < 8; i = i + 1)
        begin
          b[i] = tx_line;
          for (j = 0; j < CPB; j = j + 1) @(posedge clk);
        end
    end
  endtask


  //----------------------------------------------------------------
  // Send a full request frame.
  //----------------------------------------------------------------
  task send_request;
    input         mode;          // 1 = encrypt
    input [15:0]  aad_len;
    input [15:0]  dat_len;
    input [127:0] tag_in;
    input         feed_ct;       // 1 = send ciphertext (decrypt), 0 = plaintext
    integer i;
    begin
      uart_send(8'h41);
      uart_send(8'h45);
      uart_send({7'h0, mode});

      for (i = 0; i < 32; i = i + 1) uart_send(KEY[(31 - i) * 8 +: 8]);
      for (i = 0; i < 12; i = i + 1) uart_send(NONCE[(11 - i) * 8 +: 8]);

      uart_send(aad_len[15:8]);
      uart_send(aad_len[7:0]);
      uart_send(dat_len[15:8]);
      uart_send(dat_len[7:0]);

      for (i = 0; i < 16; i = i + 1) uart_send(tag_in[(15 - i) * 8 +: 8]);

      for (i = 0; i < aad_len; i = i + 1) uart_send(AADW[(15 - i) * 8 +: 8]);

      // The index wraps so oversized frames (test 4) still send defined
      // bytes; the DUT discards them anyway.
      for (i = 0; i < dat_len; i = i + 1)
        if (feed_ct) uart_send(ct_words[(i / 16) % 8][(15 - (i % 16)) * 8 +: 8]);
        else         uart_send(pt_words[(i / 16) % 8][(15 - (i % 16)) * 8 +: 8]);
    end
  endtask

  //----------------------------------------------------------------
  // Receive a full response frame into rsp[].
  //----------------------------------------------------------------
  task recv_response;
    output [7:0]  status;
    output [15:0] out_len;
    integer i, total;
    reg [7:0] b;
    begin
      uart_recv(b); rsp[0] = b;
      uart_recv(b); rsp[1] = b;
      uart_recv(b); rsp[2] = b; status = b;
      uart_recv(b); rsp[3] = b; out_len[15:8] = b;
      uart_recv(b); rsp[4] = b; out_len[7:0]  = b;

      if ((rsp[0] !== 8'h41) || (rsp[1] !== 8'h4b))
        begin
          $display("  FAIL: bad response magic %02x %02x", rsp[0], rsp[1]);
          errors = errors + 1;
        end

      total = 5 + 16 + out_len;
      for (i = 5; i < total; i = i + 1)
        begin
          uart_recv(b);
          rsp[i] = b;
        end
    end
  endtask

  //----------------------------------------------------------------
  // Checks on the captured response.
  //----------------------------------------------------------------
  task check_tag;
    input [127:0] expected;
    integer i;
    reg [127:0] got;
    begin
      for (i = 0; i < 16; i = i + 1)
        got[(15 - i) * 8 +: 8] = rsp[5 + i];
      if (got !== expected)
        begin
          $display("  FAIL: tag %032x, expected %032x", got, expected);
          errors = errors + 1;
        end
      else
        $display("  ok: tag %032x", got);
    end
  endtask

  task check_payload;
    input [15:0] len;
    input        want_ct;
    integer i, bad;
    reg [7:0] exp;
    begin
      bad = 0;
      for (i = 0; i < len; i = i + 1)
        begin
          if (want_ct) exp = ct_words[i / 16][(15 - (i % 16)) * 8 +: 8];
          else         exp = pt_words[i / 16][(15 - (i % 16)) * 8 +: 8];
          if (rsp[21 + i] !== exp)
            begin
              if (bad < 4)
                $display("  FAIL: byte %0d = %02x, expected %02x", i, rsp[21 + i], exp);
              bad = bad + 1;
            end
        end
      if (bad != 0)
        begin
          $display("  FAIL: %0d of %0d payload bytes wrong", bad, len);
          errors = errors + 1;
        end
      else
        $display("  ok: all %0d payload bytes match", len);
    end
  endtask


  //----------------------------------------------------------------
  // Stimulus.
  //----------------------------------------------------------------
  reg [7:0]  status;
  reg [15:0] out_len;
  integer    k;

  initial
    begin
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

      for (k = 0; k < 256; k = k + 1) rsp[k] = 8'h00;

      $display("== tb_aead_uart : bitstream wrapper (UART protocol) ==");

      repeat (20) @(posedge clk);
      btnC = 1'b0;
      repeat (40) @(posedge clk);

      //--------------------------------------------------------------
      $display("\n-- Test 1: ENCRYPT (RFC 8439 2.8.2) --");
      fork
        send_request(1'b1, AADLEN, PTLEN, 128'h0, 1'b0);
        recv_response(status, out_len);
      join
      $display("  status=%02x out_len=%0d", status, out_len);
      if (status[1] !== 1'b1) begin $display("  FAIL: tag_valid not set"); errors = errors + 1; end
      if (out_len !== PTLEN)  begin $display("  FAIL: out_len");            errors = errors + 1; end
      check_tag(TAG);
      check_payload(PTLEN, 1'b1);

      //--------------------------------------------------------------
      $display("\n-- Test 2: DECRYPT with correct tag --");
      fork
        send_request(1'b0, AADLEN, PTLEN, TAG, 1'b1);
        recv_response(status, out_len);
      join
      $display("  status=%02x out_len=%0d", status, out_len);
      if (status[0] !== 1'b1) begin $display("  FAIL: auth_ok not set"); errors = errors + 1; end
      else                        $display("  ok: auth_ok set");
      check_payload(PTLEN, 1'b0);

      //--------------------------------------------------------------
      $display("\n-- Test 3: DECRYPT with corrupted tag --");
      fork
        send_request(1'b0, AADLEN, PTLEN, TAG ^ 128'h1, 1'b1);
        recv_response(status, out_len);
      join
      $display("  status=%02x out_len=%0d", status, out_len);
      if (status[0] !== 1'b0) begin $display("  FAIL: auth_ok should be clear"); errors = errors + 1; end
      else                        $display("  ok: auth_ok clear (tag rejected)");

      //--------------------------------------------------------------
      $display("\n-- Test 4: oversized request is rejected, then resync --");
      fork
        send_request(1'b1, 16'd12, 16'd1040, 128'h0, 1'b0);   // 1040 > 1024
        recv_response(status, out_len);
      join
      $display("  status=%02x out_len=%0d", status, out_len);
      if (status[7] !== 1'b1) begin $display("  FAIL: reject bit not set"); errors = errors + 1; end
      else                        $display("  ok: request rejected");
      if (out_len !== 16'd0)  begin $display("  FAIL: out_len should be 0"); errors = errors + 1; end

      $display("\n-- Test 5: encrypt again after the rejected frame --");
      fork
        send_request(1'b1, AADLEN, PTLEN, 128'h0, 1'b0);
        recv_response(status, out_len);
      join
      $display("  status=%02x out_len=%0d", status, out_len);
      check_tag(TAG);
      check_payload(PTLEN, 1'b1);

      //--------------------------------------------------------------
      $display("\n======================================");
      if (errors == 0) $display("  ALL WRAPPER TESTS PASSED");
      else             $display("  %0d ERROR(S)", errors);
      $display("======================================");
      $finish;
    end

  // Safety net so a hung handshake does not run forever.
  initial
    begin
      #4_000_000;
      $display("TIMEOUT - simulation did not complete");
      $finish;
    end

endmodule // tb_aead_uart

`default_nettype wire

//======================================================================
// EOF tb_aead_uart.v
//======================================================================
