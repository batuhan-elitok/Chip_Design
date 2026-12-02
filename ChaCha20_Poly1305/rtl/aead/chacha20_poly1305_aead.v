//======================================================================
//
// chacha20_poly1305_aead.v
// ------------------------
// Top-level AEAD (RFC 8439) that orchestrates the secworks chacha_core
// (RFC 8439 modified: 96-bit nonce + 32-bit counter) and poly1305_core
// into ChaCha20-Poly1305 authenticated encryption / decryption.
//
// Interface: 128-bit streaming, encrypt + decrypt.
//
// Architecture:
//   * A controller sequences one-time Poly1305 key generation, AAD,
//     payload, length block and tag processing.
//   * The payload path uses two ping-pong result slots so ChaCha block
//     generation can overlap Poly1305 processing.
//   * During decryption, ciphertext is authenticated while it is accepted;
//     therefore a separate pair of 512-bit MAC buffers is not required.
//
// Byte-order convention (verified against RFC vectors, MSB-first):
//   key[255:248]=byte0, nonce[95:88]=byte0, block[127:120]=byte0,
//   chacha data_out[511:504]=keystream byte0, mac[127:120]=tag byte0.
//   => chacha data_out[511:256] maps directly onto poly key[255:0].
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module chacha20_poly1305_aead (
                               input  wire          clk,
                               input  wire          reset_n,

                               // -------- Configuration / start --------
                               input  wire          start,        // begin a new AEAD op
                               input  wire          encdec,       // 1=encrypt, 0=decrypt
                               input  wire [255:0]  key,
                               input  wire [95:0]   nonce,
                               input  wire [63:0]   aad_len_bytes, // total AAD length
                               input  wire [63:0]   pt_len_bytes,  // total PT/CT length

                               // -------- AAD stream (16-byte chunks) --------
                               input  wire          aad_valid,
                               input  wire [127:0]  aad_block,
                               output wire          aad_ready,

                               // -------- Data stream (PT in / CT out or vice versa) --------
                               input  wire          din_valid,
                               input  wire [127:0]  din_block,   // PT (enc) or CT (dec)
                               output wire          din_ready,
                               output wire [127:0]  dout_block,  // CT (enc) or PT (dec)
                               output wire          dout_valid,

                               // -------- Tag --------
                               input  wire [127:0]  tag_in,      // expected tag (decrypt)
                               output wire [127:0]  tag_out,     // produced tag (encrypt)
                               output wire          tag_valid,

                               // -------- Status --------
                               output wire          busy,
                               output wire          done,
                               output wire          auth_ok      // decrypt result
                              );


  //----------------------------------------------------------------
  // Constant parameters for the ChaCha core.
  //----------------------------------------------------------------
  localparam CHACHA_KEYLEN_256 = 1'b1;
  localparam CHACHA_ROUNDS_20  = 5'd20;

  // AEAD always feeds Poly1305 full 16-byte blocks (never partial mode);
  // the last AAD/CT block is zero-padded by this top-level instead.
  localparam POLY_BLOCKLEN_FULL = 5'd16;


  //----------------------------------------------------------------
  // FSM state encoding.
  //----------------------------------------------------------------
  localparam S_IDLE          = 5'd0;   // wait for start, latch config
  localparam S_KEYGEN        = 5'd1;   // pulse chacha init ctr=0 (data_in=0)
  localparam S_KEYGEN_WAIT   = 5'd2;   // wait keystream valid -> capture poly one-time key
  localparam S_POLY_INIT     = 5'd3;   // pulse poly init (load r,s ; clear h)
  localparam S_POLY_WAIT     = 5'd4;   // wait poly ready
  localparam S_AAD           = 5'd5;   // accept an AAD block, pulse poly next
  localparam S_AAD_WAIT      = 5'd6;   // wait poly ready, then loop / advance
  localparam S_TEXT          = 5'd7;   // pipelined message phase (producer||consumer)
  localparam S_LEN           = 5'd12;  // feed {len(AAD),len(CT)} length block to poly
  localparam S_LEN_WAIT      = 5'd13;  // wait poly ready
  localparam S_FINAL         = 5'd14;  // pulse poly finish
  localparam S_FINAL_WAIT    = 5'd15;  // wait poly ready -> capture tag (and auth)
  localparam S_TAG           = 5'd16;  // encrypt: present tag ; decrypt: auth result
  localparam S_DONE          = 5'd17;  // pulse done -> IDLE
  // (State numbers 8..11 are intentionally unused - kept free so the
  //  earlier group testbenches that key off S_TEXT=7 and S_LEN=12 still
  //  see the same markers.)

  // ---- Message-phase pipeline sub-FSM states ----
  // Producer (ChaCha side): gather input, run chacha, fill a result slot.
  localparam PR_IDLE   = 3'd0;
  localparam PR_GATHER = 3'd1;
  localparam PR_RUN    = 3'd2;
  localparam PR_WAIT   = 3'd3;
  localparam PR_MAC_WAIT = 3'd4;
  // Consumer (Poly side): drain a filled slot (emit dout + MAC).
  localparam CO_IDLE   = 2'd0;
  localparam CO_OUT    = 2'd1;
  localparam CO_WAIT   = 2'd2;


  //----------------------------------------------------------------
  // Registers (secworks style: *_reg / *_new / *_we).
  //----------------------------------------------------------------
  reg [4:0]    ctrl_reg;
  reg [4:0]    ctrl_new;
  reg          ctrl_we;

  // Latched configuration for the current operation.
  reg [255:0]  key_reg;
  reg [95:0]   nonce_reg;
  reg          encdec_reg;
  reg [63:0]   aadlen_reg;
  reg [63:0]   ptlen_reg;
  reg          load_cfg;          // FSM pulse: latch config from inputs

  // Running counter of AAD bytes still to be fed to Poly1305.
  reg [63:0]   aad_rem_reg;
  reg [63:0]   aad_rem_new;
  reg          aad_rem_we;

  // Poly1305 one-time key, captured from the counter=0 keystream.
  reg [255:0]  pkey_reg;
  reg          pkey_we;

  // ---- Message-phase pipeline (ChaCha producer || Poly consumer) ----
  //
  // The producer gathers input into ibuf and runs chacha; the consumer
  // drains a produced block (emit dout + MAC). They are decoupled by two
  // ping-pong result slots so that chacha(block k+1) overlaps poly(block k).
  //
  // ibuf : gather buffer for the block currently being produced.
  reg [511:0]  ibuf_reg;
  reg [511:0]  ibuf_new;
  reg          ibuf_we;

  // Two result slots:
  //   dbuf : chacha output (emitted on dout)
  //   nby  : payload bytes in the slot (1..64)
  //   sv   : slot valid (produced, not yet fully drained)
  // During decrypt, ciphertext is authenticated while it is gathered, so a
  // second pair of 512-bit MAC buffers is not required.
  reg [511:0]  dbuf_reg [0:1];
  reg [6:0]    nby_reg  [0:1];
  reg          sv_reg   [0:1];
  reg          prod_commit;      // producer: write wr_slot and mark it valid
  reg          slot_clr;         // consumer: mark rd_slot free

  // Producer (chacha) control.
  reg [2:0]    pst_reg, pst_new;
  reg [63:0]   prod_rem_reg, prod_rem_new;   // input bytes left to produce
  reg [1:0]    sub_g_reg, sub_g_new;         // gather sub-block index
  reg          wr_slot_reg, wr_slot_new;     // slot the producer fills next
  reg          first_blk_reg, first_blk_new; // first chacha block -> init(ctr=1)

  // Consumer (poly) control.
  reg [1:0]    cst_reg, cst_new;
  reg [63:0]   cons_rem_reg, cons_rem_new;   // output bytes left to drain
  reg [1:0]    sub_c_reg, sub_c_new;         // drain sub-block index
  reg          rd_slot_reg, rd_slot_new;     // slot the consumer drains next

  // Captured tag and auth result.
  reg [127:0]  tag_reg;
  reg          tag_we;
  reg          auth_reg;
  reg          auth_we;

  // Status flops.
  reg          done_reg;
  reg          done_new;
  reg          tagvalid_reg;
  reg          tagvalid_new;


  //----------------------------------------------------------------
  // Control signals driven by the FSM into the two cores.
  //----------------------------------------------------------------
  reg          cha_init;
  reg          cha_next;
  reg [31:0]   cha_counter;
  reg [511:0]  cha_data_in;
  wire         cha_ready;
  wire [511:0] cha_data_out;
  wire         cha_data_out_valid;

  reg          poly_init;
  reg          poly_next;
  reg          poly_finish;
  reg [127:0]  poly_block;
  reg [4:0]    poly_blocklen;
  wire         poly_ready;
  wire [127:0] poly_mac;

  // Streaming handshake outputs (combinational).
  reg          aad_ready_comb;
  reg          din_ready_comb;
  reg          dout_valid_comb;
  reg [127:0]  dout_block_comb;

  //----------------------------------------------------------------
  // AAD last-block zero padding.
  //
  // AEAD (RFC 8439) pads each section to a 16-byte boundary and feeds
  // full 16-byte blocks to Poly1305. So for the final partial AAD block
  // we keep only the valid top bytes (byte0 is at bit 127) and zero the
  // rest, then feed it with blocklen=16 (full block).
  //----------------------------------------------------------------
  wire [5:0]   aad_vbytes = (aad_rem_reg >= 64'd16) ? 6'd16 : aad_rem_reg[5:0];
  wire [7:0]   aad_shl    = (6'd16 - aad_vbytes) << 3;   // bits to drop (0..120)
  wire [127:0] aad_masked = aad_block & ({128{1'b1}} << aad_shl);

  //----------------------------------------------------------------
  // Message (S_TEXT) granularity helpers.
  //
  // pt_rem_reg is held constant across the gather/run/drain of one
  // 512-bit chacha block, so these derived quantities are stable for
  // the whole block:
  //   blk_bytes : payload bytes in the current 512-bit block (1..64)
  //   blk_subs  : number of 16-byte sub-blocks in it (1..4)
  //   sub_bytes : valid bytes in the current sub-block sub_reg (1..16)
  //----------------------------------------------------------------
  // Producer: geometry of the block currently being gathered/produced.
  wire [6:0]   pblk_bytes = (prod_rem_reg >= 64'd64) ? 7'd64 : prod_rem_reg[6:0];
  wire [2:0]   pblk_subs  = (pblk_bytes + 7'd15) >> 3'd4;        // 1..4
  wire [6:0]   psub_off   = {1'b0, sub_g_reg, 4'b0};             // 16 * sub_g
  wire [6:0]   psub_bytes = ((pblk_bytes - psub_off) >= 7'd16) ?
                            7'd16 : (pblk_bytes - psub_off);

  // Consumer: geometry of the slot currently being drained.
  wire [6:0]   cblk_bytes = nby_reg[rd_slot_reg];
  wire [2:0]   cblk_subs  = (cblk_bytes + 7'd15) >> 3'd4;        // 1..4
  wire [6:0]   csub_off   = {1'b0, sub_c_reg, 4'b0};             // 16 * sub_c
  wire [6:0]   csub_bytes = ((cblk_bytes - csub_off) >= 7'd16) ?
                            7'd16 : (cblk_bytes - csub_off);

  //----------------------------------------------------------------
  // Keep only the top `nbytes` bytes (byte0 is at bit 127), zero the
  // rest. Used to zero-pad partial sub-blocks (dout and poly feed).
  //----------------------------------------------------------------
  function [127:0] mask_top;
    input [127:0] blk;
    input [6:0]   nbytes;     // 1..16
    begin
      mask_top = blk & ({128{1'b1}} << ((7'd16 - nbytes) << 3));
    end
  endfunction

  //----------------------------------------------------------------
  // Select the 128-bit sub-block `idx` (0=top .. 3=bottom) of a 512b
  // buffer, matching the MSB-first byte layout.
  //----------------------------------------------------------------
  function [127:0] get_sub;
    input [511:0] buf512;
    input [1:0]   idx;
    begin
      case (idx)
        2'd0: get_sub = buf512[511:384];
        2'd1: get_sub = buf512[383:256];
        2'd2: get_sub = buf512[255:128];
        2'd3: get_sub = buf512[127:0];
      endcase
    end
  endfunction

  //----------------------------------------------------------------
  // Serialize a 64-bit length as 8 little-endian bytes laid out
  // MSB-first (byte0 at bit 63), i.e. a byte-swap. Used to build the
  // RFC 8439 length block {le64(aad_len), le64(ct_len)}.
  //----------------------------------------------------------------
  function [63:0] le64;
    input [63:0] x;
    begin
      le64 = {x[7:0],   x[15:8],  x[23:16], x[31:24],
              x[39:32], x[47:40], x[55:48], x[63:56]};
    end
  endfunction


  //----------------------------------------------------------------
  // Core instantiations.
  //----------------------------------------------------------------
  chacha_core chacha_inst (
    .clk(clk),
    .reset_n(reset_n),
    .init(cha_init),
    .next(cha_next),
    .key(key_reg),
    .keylen(CHACHA_KEYLEN_256),
    .nonce(nonce_reg),
    .counter(cha_counter),
    .rounds(CHACHA_ROUNDS_20),
    .data_in(cha_data_in),
    .ready(cha_ready),
    .data_out(cha_data_out),
    .data_out_valid(cha_data_out_valid)
  );

  poly1305_core poly_inst (
    .clk(clk),
    .reset_n(reset_n),
    .init(poly_init),
    .next(poly_next),
    .finish(poly_finish),
    .ready(poly_ready),
    .key(pkey_reg),
    .block(poly_block),
    .blocklen(poly_blocklen),
    .mac(poly_mac)
  );


  //----------------------------------------------------------------
  // Output connectivity.
  //----------------------------------------------------------------
  assign busy       = (ctrl_reg != S_IDLE);
  assign done       = done_reg;
  assign auth_ok    = auth_reg;
  assign tag_out    = tag_reg;
  assign tag_valid  = tagvalid_reg;
  assign aad_ready  = aad_ready_comb;
  assign din_ready  = din_ready_comb;
  assign dout_block = dout_block_comb;
  assign dout_valid = dout_valid_comb;


  //----------------------------------------------------------------
  // reg_update - all sequential state.
  //----------------------------------------------------------------
  always @(posedge clk)
    begin : reg_update
      if (!reset_n)
        begin
          ctrl_reg     <= S_IDLE;
          key_reg      <= 256'h0;
          nonce_reg    <= 96'h0;
          encdec_reg   <= 1'b0;
          aadlen_reg   <= 64'h0;
          ptlen_reg    <= 64'h0;
          aad_rem_reg   <= 64'h0;
          pkey_reg      <= 256'h0;
          ibuf_reg      <= 512'h0;
          pst_reg       <= PR_IDLE;
          cst_reg       <= CO_IDLE;
          sub_g_reg     <= 2'h0;
          sub_c_reg     <= 2'h0;
          wr_slot_reg   <= 1'b0;
          rd_slot_reg   <= 1'b0;
          sv_reg[0]     <= 1'b0;
          sv_reg[1]     <= 1'b0;
          prod_rem_reg  <= 64'h0;
          cons_rem_reg  <= 64'h0;
          first_blk_reg <= 1'b1;
          tag_reg       <= 128'h0;
          auth_reg      <= 1'b0;
          done_reg      <= 1'b0;
          tagvalid_reg  <= 1'b0;
        end
      else
        begin
          done_reg     <= done_new;
          tagvalid_reg <= tagvalid_new;

          if (ctrl_we)
            ctrl_reg <= ctrl_new;

          if (load_cfg)
            begin
              key_reg     <= key;
              nonce_reg   <= nonce;
              encdec_reg  <= encdec;
              aadlen_reg  <= aad_len_bytes;
              ptlen_reg   <= pt_len_bytes;
              aad_rem_reg <= aad_len_bytes;
            end
          else if (aad_rem_we)
            aad_rem_reg <= aad_rem_new;

          if (pkey_we)
            pkey_reg <= cha_data_out[511:256]; // first 32 keystream bytes

          // ---- Message-phase pipeline state ----
          if (load_cfg)
            begin
              pst_reg       <= PR_IDLE;
              cst_reg       <= CO_IDLE;
              sub_g_reg     <= 2'd0;
              sub_c_reg     <= 2'd0;
              wr_slot_reg   <= 1'b0;
              rd_slot_reg   <= 1'b0;
              sv_reg[0]     <= 1'b0;
              sv_reg[1]     <= 1'b0;
              first_blk_reg <= 1'b1;
              prod_rem_reg  <= pt_len_bytes;
              cons_rem_reg  <= pt_len_bytes;
            end
          else
            begin
              pst_reg       <= pst_new;
              cst_reg       <= cst_new;
              sub_g_reg     <= sub_g_new;
              sub_c_reg     <= sub_c_new;
              wr_slot_reg   <= wr_slot_new;
              rd_slot_reg   <= rd_slot_new;
              first_blk_reg <= first_blk_new;
              prod_rem_reg  <= prod_rem_new;
              cons_rem_reg  <= cons_rem_new;

              if (ibuf_we)
                ibuf_reg <= ibuf_new;

              if (prod_commit)
                begin
                  dbuf_reg[wr_slot_reg] <= cha_data_out;
                  nby_reg[wr_slot_reg]  <= pblk_bytes;
                  sv_reg[wr_slot_reg]   <= 1'b1;
                end

              if (slot_clr)
                sv_reg[rd_slot_reg] <= 1'b0;
            end

          if (tag_we)
            tag_reg <= poly_mac;

          if (auth_we)
            auth_reg <= (poly_mac == tag_in);
        end
    end // reg_update


  //----------------------------------------------------------------
  // aead_ctrl - combinational FSM and datapath control.
  // Defaults hold state and keep both cryptographic cores idle unless the
  // active state explicitly requests an operation.
  //----------------------------------------------------------------
  always @*
    begin : aead_ctrl
      // ---- Defaults (prevent latches, keep cores idle) ----
      ctrl_new        = ctrl_reg;
      ctrl_we         = 1'b0;
      load_cfg        = 1'b0;

      aad_rem_new     = aad_rem_reg;
      aad_rem_we      = 1'b0;

      pkey_we         = 1'b0;
      ibuf_new        = ibuf_reg;
      ibuf_we         = 1'b0;

      // Producer / consumer pipeline defaults (hold state).
      pst_new         = pst_reg;
      cst_new         = cst_reg;
      sub_g_new       = sub_g_reg;
      sub_c_new       = sub_c_reg;
      wr_slot_new     = wr_slot_reg;
      rd_slot_new     = rd_slot_reg;
      prod_rem_new    = prod_rem_reg;
      cons_rem_new    = cons_rem_reg;
      first_blk_new   = first_blk_reg;
      prod_commit     = 1'b0;
      slot_clr        = 1'b0;

      tag_we          = 1'b0;
      auth_we         = 1'b0;

      done_new        = 1'b0;
      tagvalid_new    = tagvalid_reg;

      cha_init        = 1'b0;
      cha_next        = 1'b0;
      cha_counter     = 32'h0;
      cha_data_in     = 512'h0;

      poly_init       = 1'b0;
      poly_next       = 1'b0;
      poly_finish     = 1'b0;
      poly_block      = 128'h0;
      poly_blocklen   = POLY_BLOCKLEN_FULL;

      aad_ready_comb  = 1'b0;
      din_ready_comb  = 1'b0;
      dout_valid_comb = 1'b0;
      dout_block_comb = 128'h0;

      case (ctrl_reg)
        //------------------------------------------------------
        S_IDLE:
          begin
            tagvalid_new = 1'b0;
            if (start)
              begin
                load_cfg = 1'b1;
                ctrl_new = S_KEYGEN;
                ctrl_we  = 1'b1;
              end
          end

        //------------------------------------------------------
        // Setup chain: generate the Poly1305 one-time key, then init poly.
        //------------------------------------------------------
        S_KEYGEN:
          begin
            // One-cycle pulse of chacha init for the counter=0 block.
            // data_in=0 so data_out is the raw keystream.
            cha_init    = 1'b1;
            cha_counter = 32'h0;
            cha_data_in = 512'h0;
            ctrl_new    = S_KEYGEN_WAIT;
            ctrl_we     = 1'b1;
          end

        S_KEYGEN_WAIT:
          begin
            // Keystream ready: capture the first 32 bytes (data_out[511:256])
            // as the Poly1305 one-time key (r || s). Held stable by the core
            // in CTRL_DONE, so no extra latch of counter/data_in is needed.
            if (cha_data_out_valid)
              begin
                pkey_we  = 1'b1;
                ctrl_new = S_POLY_INIT;
                ctrl_we  = 1'b1;
              end
          end

        S_POLY_INIT:
          begin
            // One-cycle pulse of poly init: load r (clamped) and s from
            // pkey_reg, clear the accumulator h.
            poly_init = 1'b1;
            ctrl_new  = S_POLY_WAIT;
            ctrl_we   = 1'b1;
          end

        S_POLY_WAIT:
          begin
            // poly drops ready while busy; when it returns, begin AAD.
            if (poly_ready)
              begin
                ctrl_new = S_AAD;
                ctrl_we  = 1'b1;
              end
          end

        //------------------------------------------------------
        // AAD phase: feed each 16-byte AAD block to Poly1305 as a full
        // block (blocklen=16); the last partial block is zero-padded by
        // aad_masked. Empty AAD is skipped.
        //------------------------------------------------------
        S_AAD:
          begin
            if (aad_rem_reg == 64'd0)
              begin
                // No (more) AAD -> move on to the message.
                ctrl_new = S_TEXT;
                ctrl_we  = 1'b1;
              end
            else
              begin
                // Ask for a block; when the producer offers one, feed it.
                aad_ready_comb = 1'b1;
                if (aad_valid)
                  begin
                    poly_next     = 1'b1;
                    poly_block    = aad_masked;
                    poly_blocklen = POLY_BLOCKLEN_FULL;
                    aad_rem_new   = (aad_rem_reg >= 64'd16) ?
                                    (aad_rem_reg - 64'd16) : 64'd0;
                    aad_rem_we    = 1'b1;
                    ctrl_new      = S_AAD_WAIT;
                    ctrl_we       = 1'b1;
                  end
              end
          end

        S_AAD_WAIT:
          begin
            // Wait for poly to absorb the block, then handle the next one.
            if (poly_ready)
              begin
                ctrl_new = S_AAD;
                ctrl_we  = 1'b1;
              end
          end

        //------------------------------------------------------
        // Message phase (pipelined). The producer (chacha) and the
        // consumer (poly) run concurrently, decoupled by two ping-pong
        // slots, so chacha(block k+1) overlaps poly(block k). ChaCha runs
        // autonomously after a single init/next pulse, so a single FSM can
        // drive both cores at once here (chacha via the producer logic,
        // poly via the consumer logic).
        //------------------------------------------------------
        S_TEXT:
          begin
            // ---- Producer: gather input, run chacha, fill wr_slot ----
            case (pst_reg)
              PR_IDLE:
                // Start a new block if input remains and the target slot
                // is free.
                if ((prod_rem_reg != 64'd0) && (!sv_reg[wr_slot_reg]))
                  begin
                    sub_g_new = 2'd0;
                    pst_new   = PR_GATHER;
                  end

              PR_GATHER:
                begin
                  din_ready_comb = 1'b1;
                  if (din_valid)
                    begin
                      ibuf_we  = 1'b1;
                      ibuf_new = ibuf_reg;
                      case (sub_g_reg)
                        2'd0: ibuf_new[511:384] = din_block;
                        2'd1: ibuf_new[383:256] = din_block;
                        2'd2: ibuf_new[255:128] = din_block;
                        2'd3: ibuf_new[127:0]   = din_block;
                      endcase

                      if (!encdec_reg)
                        begin
                          // On decrypt the input itself is ciphertext.  Feed
                          // it to Poly1305 now and wait for acceptance before
                          // requesting the following 16-byte word.
                          poly_next     = 1'b1;
                          poly_blocklen = POLY_BLOCKLEN_FULL;
                          poly_block    = mask_top(din_block, psub_bytes);
                          pst_new       = PR_MAC_WAIT;
                        end
                      else if (sub_g_reg == (pblk_subs - 3'd1))
                        pst_new = PR_RUN;
                      else
                        sub_g_new = sub_g_reg + 2'd1;
                    end
                end

              PR_MAC_WAIT:
                if (poly_ready)
                  begin
                    if (sub_g_reg == (pblk_subs - 3'd1))
                      pst_new = PR_RUN;
                    else
                      begin
                        sub_g_new = sub_g_reg + 2'd1;
                        pst_new   = PR_GATHER;
                      end
                  end

              PR_RUN:
                begin
                  // First message block: init with counter=1. Later blocks:
                  // next (chacha auto-increments the counter).
                  cha_data_in = ibuf_reg;
                  if (first_blk_reg)
                    begin
                      cha_init    = 1'b1;
                      cha_counter = 32'd1;
                    end
                  else
                    cha_next = 1'b1;
                  pst_new = PR_WAIT;
                end

              PR_WAIT:
                begin
                  cha_data_in = ibuf_reg;   // hold for the final XOR
                  if (cha_data_out_valid)
                    begin
                      prod_commit   = 1'b1;   // fill wr_slot (dbuf/nby/sv)
                      prod_rem_new  = prod_rem_reg - {57'h0, pblk_bytes};
                      first_blk_new = 1'b0;
                      wr_slot_new   = ~wr_slot_reg;
                      pst_new       = PR_IDLE;
                    end
                end

              default: pst_new = PR_IDLE;
            endcase

            // ---- Consumer: drain rd_slot (emit dout + feed poly) ----
            case (cst_reg)
              CO_IDLE:
                if (sv_reg[rd_slot_reg])
                  begin
                    sub_c_new = 2'd0;
                    cst_new   = CO_OUT;
                  end

              CO_OUT:
                begin
                  // Emit the plaintext/ciphertext sub-block. Encrypt output is
                  // the ciphertext and is authenticated here. Decrypt input
                  // was already authenticated by the producer while gathered.
                  dout_valid_comb = 1'b1;
                  dout_block_comb = mask_top(get_sub(dbuf_reg[rd_slot_reg], sub_c_reg),
                                             csub_bytes);
                  if (encdec_reg)
                    begin
                      poly_next     = 1'b1;
                      poly_blocklen = POLY_BLOCKLEN_FULL;
                      poly_block    = mask_top(get_sub(dbuf_reg[rd_slot_reg], sub_c_reg),
                                               csub_bytes);
                      cst_new = CO_WAIT;
                    end
                  else if (sub_c_reg == (cblk_subs - 3'd1))
                    begin
                      slot_clr     = 1'b1;
                      cons_rem_new = cons_rem_reg - {57'h0, cblk_bytes};
                      rd_slot_new  = ~rd_slot_reg;
                      sub_c_new    = 2'd0;
                      cst_new      = CO_IDLE;
                    end
                  else
                    begin
                      sub_c_new = sub_c_reg + 2'd1;
                      cst_new   = CO_OUT;
                    end
                end

              CO_WAIT:
                if (poly_ready)
                  begin
                    if (sub_c_reg == (cblk_subs - 3'd1))
                      begin
                        // Slot fully drained: free it, advance.
                        slot_clr     = 1'b1;
                        cons_rem_new = cons_rem_reg - {57'h0, cblk_bytes};
                        rd_slot_new  = ~rd_slot_reg;
                        sub_c_new    = 2'd0;
                        cst_new      = CO_IDLE;
                      end
                    else
                      begin
                        sub_c_new = sub_c_reg + 2'd1;
                        cst_new   = CO_OUT;
                      end
                  end

              default: cst_new = CO_IDLE;
            endcase

            // ---- Whole message produced and drained -> lengths block ----
            if ((prod_rem_reg == 64'd0) && (cons_rem_reg == 64'd0) &&
                (pst_reg == PR_IDLE) && (cst_reg == CO_IDLE))
              begin
                ctrl_new = S_LEN;
                ctrl_we  = 1'b1;
              end
          end

        //------------------------------------------------------
        // Closing phase: length block -> finish -> tag.
        //------------------------------------------------------
        S_LEN:
          begin
            // Final MAC block = len(AAD) || len(CT), each 8 bytes little
            // endian, as one full 16-byte Poly1305 block.
            poly_next     = 1'b1;
            poly_block    = {le64(aadlen_reg), le64(ptlen_reg)};
            poly_blocklen = POLY_BLOCKLEN_FULL;
            ctrl_new      = S_LEN_WAIT;
            ctrl_we       = 1'b1;
          end

        S_LEN_WAIT:
          begin
            if (poly_ready)
              begin
                ctrl_new = S_FINAL;
                ctrl_we  = 1'b1;
              end
          end

        S_FINAL:
          begin
            // Pulse poly finish: mac = (h mod p) + s.
            poly_finish = 1'b1;
            ctrl_new    = S_FINAL_WAIT;
            ctrl_we     = 1'b1;
          end

        S_FINAL_WAIT:
          begin
            if (poly_ready)
              begin
                // mac is valid; capture the tag, and for decrypt latch the
                // authentication result (constant-time compare).
                tag_we = 1'b1;               // tag_reg <= poly_mac
                if (!encdec_reg)
                  auth_we = 1'b1;            // auth_reg <= (poly_mac == tag_in)
                ctrl_new = S_TAG;
                ctrl_we  = 1'b1;
              end
          end

        S_TAG:
          begin
            // Encrypt: expose the produced tag. Decrypt: auth_reg already
            // holds the verification result.
            if (encdec_reg)
              tagvalid_new = 1'b1;
            ctrl_new = S_DONE;
            ctrl_we  = 1'b1;
          end

        //------------------------------------------------------
        S_DONE:
          begin
            done_new = 1'b1;
            ctrl_new = S_IDLE;
            ctrl_we  = 1'b1;
          end

        //------------------------------------------------------
        default:
          begin
            ctrl_new = S_IDLE;
            ctrl_we  = 1'b1;
          end
      endcase
    end // aead_ctrl

endmodule // chacha20_poly1305_aead

`default_nettype wire

//======================================================================
// EOF chacha20_poly1305_aead.v
//======================================================================
