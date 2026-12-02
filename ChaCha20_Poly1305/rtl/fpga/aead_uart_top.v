//======================================================================
//
// aead_uart_top.v
// ---------------
// Bitstream wrapper for the ChaCha20-Poly1305 AEAD core, targeting the
// Digilent Basys 3 (xc7a35tcpg236-1, 100 MHz).
//
// The AEAD core has ~700 pins worth of interface, so it cannot be
// brought out to the board directly. This wrapper puts a byte protocol
// on the USB-UART instead: a host sends a request frame (key, nonce,
// AAD, payload), the wrapper runs the core, and sends the result
// (ciphertext/plaintext + tag + status) back.
//
// ---------------------------------------------------------------------
// REQUEST frame (host -> FPGA), all fields big-endian / byte 0 first:
//
//   offset  size  field
//   ------  ----  ---------------------------------------------------
//        0     2  magic     0x41 0x45  ("AE")
//        2     1  mode      0x01 = encrypt, 0x00 = decrypt
//        3    32  key
//       35    12  nonce
//       47     2  aad_len   (bytes, <= MAX_AAD_BYTES)
//       49     2  pt_len    (bytes, <= MAX_DAT_BYTES)
//       51    16  tag_in    (expected tag; ignored when encrypting)
//       67   aad_len  AAD bytes
//        .   pt_len   payload bytes (plaintext on encrypt, ct on decrypt)
//
// RESPONSE frame (FPGA -> host):
//
//   offset  size  field
//   ------  ----  ---------------------------------------------------
//        0     2  magic     0x41 0x4B  ("AK")
//        2     1  status    bit0 = auth_ok (decrypt)
//                           bit1 = tag_valid (encrypt)
//                           bit6 = watchdog timeout
//                           bit7 = request rejected (length too large)
//        3     2  out_len   (bytes; 0 when status bit7/bit6 set)
//        5    16  tag       (produced tag on encrypt; 0 otherwise)
//       21  out_len  output bytes (ciphertext on encrypt, pt on decrypt)
//
// The wrapper resynchronises on the "AE" magic, so a truncated or
// malformed frame costs at most one transaction.
//
// ---------------------------------------------------------------------
// Buffering notes:
//   * The AEAD core has no backpressure on dout_valid and streams a
//     128-bit word per handshake, far faster than the UART can move
//     bytes. So the whole message is buffered on-chip: the request is
//     collected into din_mem before `start`, and the result is captured
//     into dout_mem as it comes out. The UART only ever talks to memory.
//   * The buffers are small register arrays with asynchronous reads,
//     which Vivado maps to distributed (LUT) RAM. That keeps the feed
//     logic trivial: din_block/aad_block are always presented
//     combinationally, so the core never stalls waiting for input.
//
// Byte order inside a 128-bit word matches the core's convention:
// byte 0 sits at bits [127:120].
//
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module aead_uart_top #(
                       parameter integer CLK_HZ        = 100_000_000,
                       parameter integer BAUD          = 115200,
                       parameter integer MAX_AAD_BYTES = 256,
                       parameter integer MAX_DAT_BYTES = 1024
                      )
                      (
                       input  wire        clk,     // 100 MHz board clock
                       input  wire        btnC,    // reset button
                       input  wire        RsRx,    // USB-UART receive
                       output wire        RsTx,    // USB-UART transmit
                       output wire [15:0] led
                      );

  localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;

  // Buffer geometry (in 16-byte words).
  localparam integer AAD_WORDS = MAX_AAD_BYTES / 16;   // 16
  localparam integer DAT_WORDS = MAX_DAT_BYTES / 16;   // 64

  // Frame constants.
  localparam [7:0] MAGIC_REQ0 = 8'h41;   // 'A'
  localparam [7:0] MAGIC_REQ1 = 8'h45;   // 'E'
  localparam [7:0] MAGIC_RSP0 = 8'h41;   // 'A'
  localparam [7:0] MAGIC_RSP1 = 8'h4B;   // 'K'

  // Header bytes that follow the magic + mode byte: key(32) + nonce(12)
  // + aad_len(2) + pt_len(2) + tag_in(16) = 64 bytes, shifted MSB-first
  // into one 512-bit register.
  localparam integer HDR_BYTES = 64;

  // Watchdog: if the core has not finished after this many cycles the
  // wrapper gives up and answers with the timeout status bit set.
  localparam [27:0] WDT_LIMIT = 28'h7FF_FFFF;   // ~1.3 s @ 100 MHz


  //----------------------------------------------------------------
  // Wrapper FSM states.
  //----------------------------------------------------------------
  localparam [3:0] W_MAGIC0 = 4'd0;   // hunt for 'A'
  localparam [3:0] W_MAGIC1 = 4'd1;   // expect 'E'
  localparam [3:0] W_MODE   = 4'd2;   // encrypt/decrypt selector
  localparam [3:0] W_HDR    = 4'd3;   // 64 header bytes
  localparam [3:0] W_AAD    = 4'd4;   // aad_len AAD bytes
  localparam [3:0] W_DAT    = 4'd5;   // pt_len payload bytes
  localparam [3:0] W_RUN    = 4'd6;   // drive the AEAD core
  localparam [3:0] W_TXHDR  = 4'd7;   // response magic/status/length
  localparam [3:0] W_TXTAG  = 4'd8;   // 16 tag bytes
  localparam [3:0] W_TXDAT  = 4'd9;   // out_len result bytes

  reg [3:0] state;


  //----------------------------------------------------------------
  // Reset: power-on reset ORed with the (synchronised) centre button.
  //----------------------------------------------------------------
  reg [3:0] por_reg = 4'hF;
  reg       btn_meta;
  reg       btn_sync;

  always @(posedge clk)
    begin
      if (por_reg != 4'h0)
        por_reg <= por_reg - 4'h1;
      btn_meta <= btnC;
      btn_sync <= btn_meta;
    end

  wire rst = (por_reg != 4'h0) | btn_sync;


  //----------------------------------------------------------------
  // UART.
  //----------------------------------------------------------------
  wire [7:0] rx_data;
  wire       rx_valid;
  reg  [7:0] tx_dat;
  reg        tx_go;
  wire       tx_busy;

  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
    .clk(clk),
    .rst(rst),
    .rx(RsRx),
    .rx_data(rx_data),
    .rx_valid(rx_valid)
  );

  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
    .clk(clk),
    .rst(rst),
    .tx_start(tx_go),
    .tx_data(tx_dat),
    .tx(RsTx),
    .tx_busy(tx_busy)
  );


  //----------------------------------------------------------------
  // Request state captured from the header.
  //----------------------------------------------------------------
  reg [511:0] hdr_sr;          // key||nonce||aad_len||pt_len||tag_in
  reg [6:0]   hdr_cnt;         // 0..63
  reg         mode_reg;        // 1 = encrypt

  reg [255:0] key_reg;
  reg [95:0]  nonce_reg;
  reg [15:0]  aad_len_reg;
  reg [15:0]  pt_len_reg;
  reg [127:0] tagin_reg;

  reg [15:0]  rx_bcnt;         // bytes consumed in the AAD / payload phase
  reg         reject_reg;      // request too large -> drain and NAK
  reg         wdt_reg;         // watchdog fired


  //----------------------------------------------------------------
  // Message buffers. Written a 16-byte word at a time from the UART,
  // read combinationally by the AEAD feed logic.
  //----------------------------------------------------------------
  reg [127:0] aad_mem  [0:AAD_WORDS-1];
  reg [127:0] din_mem  [0:DAT_WORDS-1];
  reg [127:0] dout_mem [0:DAT_WORDS-1];

  // Byte packer: bytes land MSB-first, so byte 0 ends up at [127:120].
  reg [127:0] pk_sr;
  reg [3:0]   pk_idx;          // byte position within the current word
  reg [6:0]   pk_addr;         // word address being filled

  function [127:0] put_byte;
    input [127:0] word;
    input [3:0]   idx;
    input [7:0]   b;
    begin
      put_byte = word;
      put_byte[(15 - idx) * 8 +: 8] = b;
    end
  endfunction

  wire [127:0] pk_next = put_byte(pk_sr, pk_idx, rx_data);

  // Word counts for the current request (ceil(len / 16)).
  wire [15:0] aad_len_r = aad_len_reg + 16'd15;
  wire [15:0] pt_len_r  = pt_len_reg  + 16'd15;
  wire [6:0]  aad_words = aad_len_r[10:4];
  wire [6:0]  dat_words = pt_len_r[10:4];

  // The header shift register with the byte arriving this cycle merged
  // in, so the field split can be done on the completing byte.
  wire [511:0] hdr_full = {hdr_sr[503:0], rx_data};


  //----------------------------------------------------------------
  // AEAD core interface.
  //----------------------------------------------------------------
  reg          aead_start;
  wire         aead_busy;
  wire         aead_done;
  wire         aead_auth_ok;
  wire         aead_tag_valid;
  wire [127:0] aead_tag_out;

  wire         aad_ready;
  wire         din_ready;
  wire [127:0] dout_block;
  wire         dout_valid;

  // Read pointers into the request buffers; the wrapper is always able
  // to supply the next word, so *_valid is just "not exhausted yet".
  reg [6:0]    aad_rd;
  reg [6:0]    din_rd;
  reg [6:0]    dout_wr;

  wire         aad_valid_w  = (aad_rd != aad_words);
  wire         din_valid_w  = (din_rd != dat_words);
  wire [127:0] aad_block_w  = aad_mem[aad_rd[3:0]];
  wire [127:0] din_block_w  = din_mem[din_rd[5:0]];

  chacha20_poly1305_aead aead_inst (
    .clk(clk),
    .reset_n(~rst),

    .start(aead_start),
    .encdec(mode_reg),
    .key(key_reg),
    .nonce(nonce_reg),
    .aad_len_bytes({48'h0, aad_len_reg}),
    .pt_len_bytes({48'h0, pt_len_reg}),

    .aad_valid(aad_valid_w),
    .aad_block(aad_block_w),
    .aad_ready(aad_ready),

    .din_valid(din_valid_w),
    .din_block(din_block_w),
    .din_ready(din_ready),
    .dout_block(dout_block),
    .dout_valid(dout_valid),

    .tag_in(tagin_reg),
    .tag_out(aead_tag_out),
    .tag_valid(aead_tag_valid),

    .busy(aead_busy),
    .done(aead_done),
    .auth_ok(aead_auth_ok)
  );


  //----------------------------------------------------------------
  // Result captured at the `done` pulse. tag_valid / auth_ok are only
  // asserted in the closing states and cleared again in S_IDLE, so they
  // must be latched exactly when done goes high.
  //----------------------------------------------------------------
  reg [127:0] tag_hold;
  reg [7:0]   status_hold;

  reg [27:0]  wdt_cnt;


  //----------------------------------------------------------------
  // Response transmit shifter. Every phase loads a 128-bit chunk and
  // clocks out tx_n bytes from the top.
  //----------------------------------------------------------------
  reg [127:0] tx_sr;
  reg [4:0]   tx_n;            // bytes left in tx_sr
  reg [15:0]  tx_rem;          // payload bytes left to send
  reg [6:0]   tx_addr;         // dout_mem word being sent

  wire        tx_issue = (!tx_busy) && (!tx_go);

  wire [15:0] out_len   = (reject_reg | wdt_reg) ? 16'd0 : pt_len_reg;
  wire [15:0] tx_rem_m1 = tx_rem - 16'd1;


  //----------------------------------------------------------------
  // Main FSM.
  //----------------------------------------------------------------
  integer i;

  always @(posedge clk)
    begin
      if (rst)
        begin
          state       <= W_MAGIC0;
          hdr_sr      <= 512'h0;
          hdr_cnt     <= 7'd0;
          mode_reg    <= 1'b0;
          key_reg     <= 256'h0;
          nonce_reg   <= 96'h0;
          aad_len_reg <= 16'h0;
          pt_len_reg  <= 16'h0;
          tagin_reg   <= 128'h0;
          rx_bcnt     <= 16'h0;
          reject_reg  <= 1'b0;
          wdt_reg     <= 1'b0;
          pk_sr       <= 128'h0;
          pk_idx      <= 4'h0;
          pk_addr     <= 7'h0;
          aead_start  <= 1'b0;
          aad_rd      <= 7'h0;
          din_rd      <= 7'h0;
          dout_wr     <= 7'h0;
          tag_hold    <= 128'h0;
          status_hold <= 8'h0;
          wdt_cnt     <= 28'h0;
          tx_sr       <= 128'h0;
          tx_n        <= 5'h0;
          tx_rem      <= 16'h0;
          tx_addr     <= 7'h0;
          tx_dat      <= 8'h0;
          tx_go       <= 1'b0;
        end
      else
        begin
          // Defaults: both are single-cycle pulses.
          aead_start <= 1'b0;
          tx_go      <= 1'b0;

          case (state)
            //----------------------------------------------------------
            // Frame sync.
            //----------------------------------------------------------
            W_MAGIC0:
              if (rx_valid && (rx_data == MAGIC_REQ0))
                state <= W_MAGIC1;

            W_MAGIC1:
              if (rx_valid)
                begin
                  if (rx_data == MAGIC_REQ1)
                    begin
                      hdr_cnt <= 7'd0;
                      state   <= W_MODE;
                    end
                  else if (rx_data == MAGIC_REQ0)
                    state <= W_MAGIC1;   // "AA E" - stay armed
                  else
                    state <= W_MAGIC0;
                end

            W_MODE:
              if (rx_valid)
                begin
                  mode_reg <= rx_data[0];
                  state    <= W_HDR;
                end

            //----------------------------------------------------------
            // 64 header bytes, shifted in MSB-first.
            //----------------------------------------------------------
            W_HDR:
              if (rx_valid)
                begin
                  hdr_sr <= {hdr_sr[503:0], rx_data};
                  if (hdr_cnt == (HDR_BYTES - 1))
                    begin
                      // Field split of the completed shift register.
                      key_reg     <= hdr_full[511:256];
                      nonce_reg   <= hdr_full[255:160];
                      aad_len_reg <= hdr_full[159:144];
                      pt_len_reg  <= hdr_full[143:128];
                      tagin_reg   <= hdr_full[127:0];

                      // Oversized requests are still drained off the wire
                      // (so the next frame stays aligned) but not stored.
                      reject_reg <= (hdr_full[159:144] > MAX_AAD_BYTES) ||
                                    (hdr_full[143:128] > MAX_DAT_BYTES);

                      rx_bcnt <= 16'h0;
                      pk_sr   <= 128'h0;
                      pk_idx  <= 4'h0;
                      pk_addr <= 7'h0;
                      state   <= W_AAD;
                    end
                  else
                    hdr_cnt <= hdr_cnt + 7'd1;
                end

            //----------------------------------------------------------
            // AAD payload -> aad_mem.
            //----------------------------------------------------------
            W_AAD:
              begin
                if (aad_len_reg == 16'h0)
                  begin
                    rx_bcnt <= 16'h0;
                    pk_sr   <= 128'h0;
                    pk_idx  <= 4'h0;
                    pk_addr <= 7'h0;
                    state   <= W_DAT;
                  end
                else if (rx_valid)
                  begin
                    // A word closes on the 16th byte or on the last byte
                    // of the section (the tail stays zero-padded, which is
                    // what RFC 8439 feeds to Poly1305 anyway).
                    if ((pk_idx == 4'd15) || ((rx_bcnt + 16'd1) == aad_len_reg))
                      begin
                        if (!reject_reg)
                          aad_mem[pk_addr[3:0]] <= pk_next;
                        pk_addr <= pk_addr + 7'd1;
                        pk_sr   <= 128'h0;
                        pk_idx  <= 4'h0;
                      end
                    else
                      begin
                        pk_sr  <= pk_next;
                        pk_idx <= pk_idx + 4'd1;
                      end

                    if ((rx_bcnt + 16'd1) == aad_len_reg)
                      begin
                        rx_bcnt <= 16'h0;
                        pk_addr <= 7'h0;
                        state   <= W_DAT;
                      end
                    else
                      rx_bcnt <= rx_bcnt + 16'd1;
                  end
              end

            //----------------------------------------------------------
            // Message payload -> din_mem.
            //----------------------------------------------------------
            W_DAT:
              begin
                if (pt_len_reg == 16'h0)
                  begin
                    aad_rd     <= 7'h0;
                    din_rd     <= 7'h0;
                    dout_wr    <= 7'h0;
                    wdt_cnt    <= 28'h0;
                    wdt_reg    <= 1'b0;
                    aead_start <= ~reject_reg;
                    state      <= reject_reg ? W_TXHDR : W_RUN;
                    if (reject_reg)
                      begin
                        tx_sr <= {MAGIC_RSP0, MAGIC_RSP1, 8'h80, 16'h0, 88'h0};
                        tx_n  <= 5'd5;
                      end
                  end
                else if (rx_valid)
                  begin
                    if ((pk_idx == 4'd15) || ((rx_bcnt + 16'd1) == pt_len_reg))
                      begin
                        if (!reject_reg)
                          din_mem[pk_addr[5:0]] <= pk_next;
                        pk_addr <= pk_addr + 7'd1;
                        pk_sr   <= 128'h0;
                        pk_idx  <= 4'h0;
                      end
                    else
                      begin
                        pk_sr  <= pk_next;
                        pk_idx <= pk_idx + 4'd1;
                      end

                    if ((rx_bcnt + 16'd1) == pt_len_reg)
                      begin
                        aad_rd     <= 7'h0;
                        din_rd     <= 7'h0;
                        dout_wr    <= 7'h0;
                        wdt_cnt    <= 28'h0;
                        wdt_reg    <= 1'b0;
                        aead_start <= ~reject_reg;
                        state      <= reject_reg ? W_TXHDR : W_RUN;
                        if (reject_reg)
                          begin
                            tx_sr <= {MAGIC_RSP0, MAGIC_RSP1, 8'h80, 16'h0, 88'h0};
                            tx_n  <= 5'd5;
                          end
                      end
                    else
                      rx_bcnt <= rx_bcnt + 16'd1;
                  end
              end

            //----------------------------------------------------------
            // Run: advance the read pointers on each core handshake and
            // capture every output word as it appears.
            //----------------------------------------------------------
            W_RUN:
              begin
                if (aad_ready && aad_valid_w)
                  aad_rd <= aad_rd + 7'd1;

                if (din_ready && din_valid_w)
                  din_rd <= din_rd + 7'd1;

                if (dout_valid && (dout_wr != DAT_WORDS[6:0]))
                  begin
                    dout_mem[dout_wr[5:0]] <= dout_block;
                    dout_wr <= dout_wr + 7'd1;
                  end

                wdt_cnt <= wdt_cnt + 28'd1;

                if (aead_done)
                  begin
                    tag_hold    <= aead_tag_out;
                    status_hold <= {6'h0, aead_tag_valid, aead_auth_ok};
                    tx_sr       <= {MAGIC_RSP0, MAGIC_RSP1,
                                    {6'h0, aead_tag_valid, aead_auth_ok},
                                    pt_len_reg, 88'h0};
                    tx_n        <= 5'd5;
                    state       <= W_TXHDR;
                  end
                else if (wdt_cnt == WDT_LIMIT)
                  begin
                    wdt_reg     <= 1'b1;
                    tag_hold    <= 128'h0;
                    status_hold <= 8'h40;
                    tx_sr       <= {MAGIC_RSP0, MAGIC_RSP1, 8'h40, 16'h0, 88'h0};
                    tx_n        <= 5'd5;
                    state       <= W_TXHDR;
                  end
              end

            //----------------------------------------------------------
            // Response: 5 header bytes, 16 tag bytes, then the payload.
            //----------------------------------------------------------
            W_TXHDR:
              if (tx_issue)
                begin
                  tx_dat <= tx_sr[127:120];
                  tx_go  <= 1'b1;
                  tx_sr  <= {tx_sr[119:0], 8'h0};
                  if (tx_n == 5'd1)
                    begin
                      tx_sr   <= tag_hold;
                      tx_n    <= 5'd16;
                      tx_rem  <= out_len;
                      tx_addr <= 7'h0;
                      state   <= W_TXTAG;
                    end
                  else
                    tx_n <= tx_n - 5'd1;
                end

            W_TXTAG:
              if (tx_issue)
                begin
                  tx_dat <= tx_sr[127:120];
                  tx_go  <= 1'b1;
                  tx_sr  <= {tx_sr[119:0], 8'h0};
                  if (tx_n == 5'd1)
                    begin
                      if (tx_rem == 16'h0)
                        state <= W_MAGIC0;
                      else
                        begin
                          tx_sr   <= dout_mem[tx_addr[5:0]];
                          tx_addr <= tx_addr + 7'd1;
                          tx_n    <= (tx_rem >= 16'd16) ? 5'd16 : tx_rem[4:0];
                          state   <= W_TXDAT;
                        end
                    end
                  else
                    tx_n <= tx_n - 5'd1;
                end

            W_TXDAT:
              if (tx_issue)
                begin
                  tx_dat <= tx_sr[127:120];
                  tx_go  <= 1'b1;
                  tx_sr  <= {tx_sr[119:0], 8'h0};
                  tx_rem <= tx_rem - 16'd1;
                  if (tx_n == 5'd1)
                    begin
                      if (tx_rem == 16'd1)
                        state <= W_MAGIC0;     // frame complete
                      else
                        begin
                          tx_sr   <= dout_mem[tx_addr[5:0]];
                          tx_addr <= tx_addr + 7'd1;
                          tx_n    <= (tx_rem_m1 >= 16'd16) ? 5'd16 : tx_rem_m1[4:0];
                        end
                    end
                  else
                    tx_n <= tx_n - 5'd1;
                end

            default: state <= W_MAGIC0;
          endcase
        end
    end


  //----------------------------------------------------------------
  // Status LEDs.
  //----------------------------------------------------------------
  reg [26:0] hb_cnt = 27'd0;
  always @(posedge clk)
    hb_cnt <= hb_cnt + 27'd1;

  assign led[0]     = status_hold[0];   // auth_ok    (last decrypt)
  assign led[1]     = status_hold[1];   // tag_valid  (last encrypt)
  assign led[2]     = aead_busy;
  assign led[3]     = reject_reg;
  assign led[4]     = wdt_reg;
  assign led[5]     = mode_reg;
  assign led[6]     = tx_busy;
  assign led[7]     = 1'b0;
  assign led[11:8]  = state;
  assign led[14:12] = 3'b000;
  assign led[15]    = hb_cnt[26];       // heartbeat: the bitstream is alive

endmodule // aead_uart_top

`default_nettype wire

//======================================================================
// EOF aead_uart_top.v
//======================================================================
