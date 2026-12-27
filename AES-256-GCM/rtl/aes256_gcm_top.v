`timescale 1ns/1ps
`default_nettype none
// NIST SP 800-38D AES-256-GCM Authenticated Encryption / Decryption Engine.
// Dual key-provisioning interface:
//   - Standalone mode (use_sec_key=0): external 256-bit ext_key
//   - ML-KEM-1024 mode (use_sec_key=1): direct 8-bit secret channel (sec_key_*) via key_stream_loader
// Features:
//   - 96-bit IV (J0 = IV || 32'h0000_0001, ICB = IV || 32'h0000_0002, inc32 counter)
//   - 128-bit AXI-Stream input (AAD: tuser=1, Payload: tuser=0) & output with full backpressure
//   - Variable-length AAD and Payload (0 bytes, multi-block, partial last blocks 1..15B via tkeep)
//   - Constant-time 128-bit Tag verification in decrypt mode (auth_ok / auth_fail)
//   - Synchronous zeroize wiping all key, subkey, counter, GHASH, and AES registers
module aes256_gcm_top (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         zeroize,

    // Key provisioning interface
    input  wire         use_sec_key,
    input  wire [255:0] ext_key,
    input  wire         sec_key_accept,
    input  wire         sec_key_abort,
    input  wire         sec_key_valid,
    input  wire [7:0]   sec_key_data,
    input  wire         sec_key_last,
    output wire         sec_key_ready,
    output wire         key_loaded,
    output wire         key_err,

    // Session control
    input  wire         start,
    input  wire         mode_dec,      // 0 = encrypt, 1 = decrypt
    input  wire         has_aad,       // 1 = expect AAD beats (tuser=1) before payload
    input  wire         has_data,      // 1 = expect payload beats (tuser=0)
    input  wire [95:0]  iv,            // 96-bit IV (SP 800-38D)
    input  wire [127:0] exp_tag,       // Expected 128-bit Tag for decrypt verification
    output wire         ready,
    output wire         busy,
    output reg          done,

    // 128-bit AXI-Stream Slave (AAD with tuser=1, Plaintext/Ciphertext with tuser=0)
    input  wire [127:0] s_axis_tdata,
    input  wire [15:0]  s_axis_tkeep,  // MSB-aligned byte enables (bit 15 = [127:120], bit 0 = [7:0])
    input  wire         s_axis_tlast,
    input  wire         s_axis_tuser,  // 1 = AAD, 0 = Data
    input  wire         s_axis_tvalid,
    output wire         s_axis_tready,

    // 128-bit AXI-Stream Master (Ciphertext in encrypt, Plaintext in decrypt)
    output reg  [127:0] m_axis_tdata,
    output reg  [15:0]  m_axis_tkeep,
    output reg          m_axis_tlast,
    output reg          m_axis_tvalid,
    input  wire         m_axis_tready,

    // Tag & constant-time authentication status
    output reg  [127:0] tag_out,
    output reg          tag_valid,
    output reg          auth_ok,
    output reg          auth_fail
);
    // FSM States
    localparam [3:0] ST_IDLE       = 4'd0,
                     ST_CALC_H     = 4'd1,
                     ST_CALC_EKJ0  = 4'd2,
                     ST_AAD_WAIT   = 4'd3,
                     ST_AAD_GHASH  = 4'd4,
                     ST_DATA_WAIT  = 4'd5,
                     ST_DATA_AES   = 4'd6,
                     ST_DATA_GHASH = 4'd7,
                     ST_LEN_START  = 4'd8,
                     ST_LEN_GHASH  = 4'd9,
                     ST_DRAIN_OUT  = 4'd10,
                     ST_FINALIZE   = 4'd11;

    reg  [3:0]   state;

    // Session registers
    reg  [255:0] key_reg;
    reg  [95:0]  iv_r;
    reg  [31:0]  ctr_reg;
    reg  [127:0] ek_j0_reg;
    reg  [127:0] exp_tag_r;
    reg          mode_dec_r;
    reg          has_aad_r;
    reg          has_data_r;
    reg  [63:0]  aad_bits;
    reg  [63:0]  data_bits;

    // Current block / output staging registers
    reg  [127:0] in_data_r;
    reg  [15:0]  in_keep_r;
    reg          last_beat_r;
    reg  [127:0] pending_out;
    reg  [15:0]  pending_keep;
    reg          pending_last;
    reg          pending_valid;
    reg          ghash_fin;

    // Submodule controls
    reg          aes_start;
    reg  [127:0] aes_block_in;
    wire         aes_busy;
    wire         aes_done;
    wire [127:0] aes_block_out;

    reg          ghash_init_h;
    reg  [127:0] ghash_h_in;
    reg          ghash_clear_y;
    reg          ghash_start;
    reg  [127:0] ghash_block_in;
    wire         ghash_busy;
    wire         ghash_done;
    wire [127:0] ghash_y_out;

    // Internal secret key loader
    wire [255:0] sec_key_val;
    wire         sec_key_loaded;
    wire         sec_key_err;

    key_stream_loader u_key_loader (
        .clk          (clk),
        .rst_n        (rst_n),
        .zeroize      (zeroize),
        .abort_wipe   (sec_key_abort),
        .accept_en    (sec_key_accept && (state == ST_IDLE)),
        .sec_key_valid(sec_key_valid),
        .sec_key_data (sec_key_data),
        .sec_key_last (sec_key_last),
        .sec_key_ready(sec_key_ready),
        .key_out      (sec_key_val),
        .key_loaded   (sec_key_loaded),
        .key_err      (sec_key_err)
    );

    assign key_loaded = sec_key_loaded;
    assign key_err    = sec_key_err;

    aes256_core u_aes (
        .clk      (clk),
        .rst_n    (rst_n),
        .zeroize  (zeroize),
        .start    (aes_start),
        .key_in   (key_reg),
        .block_in (aes_block_in),
        .busy     (aes_busy),
        .done     (aes_done),
        .block_out(aes_block_out)
    );

    ghash_core u_ghash (
        .clk     (clk),
        .rst_n   (rst_n),
        .zeroize (zeroize),
        .init_h  (ghash_init_h),
        .h_in    (ghash_h_in),
        .clear_y (ghash_clear_y),
        .start   (ghash_start),
        .block_in(ghash_block_in),
        .busy    (ghash_busy),
        .done    (ghash_done),
        .y_out   (ghash_y_out)
    );

    // Byte-enable helpers (pure combinational, zero latches)
    function [127:0] keep_to_mask;
        input [15:0] keep;
        integer k;
        begin
            for (k = 0; k < 16; k = k + 1) begin
                keep_to_mask[k*8 +: 8] = keep[k] ? 8'hFF : 8'h00;
            end
        end
    endfunction

    function [7:0] keep_to_bits;
        input [15:0] keep;
        reg [4:0] cnt;
        integer k;
        begin
            cnt = 5'd0;
            for (k = 0; k < 16; k = k + 1) begin
                cnt = cnt + {4'd0, keep[k]};
            end
            keep_to_bits = {cnt, 3'b000};
        end
    endfunction

    assign ready = (state == ST_IDLE) && !zeroize && (!use_sec_key || sec_key_loaded);
    assign busy  = (state != ST_IDLE);

    assign s_axis_tready = !zeroize && (
        ((state == ST_AAD_WAIT)  &&  s_axis_tuser) ||
        ((state == ST_DATA_WAIT) && !s_axis_tuser)
    );

    wire [127:0] in_mask_cur   = keep_to_mask(in_keep_r);
    wire [127:0] aes_xored_out = (in_data_r ^ aes_block_out) & in_mask_cur;
    wire [127:0] ct_for_ghash  = mode_dec_r ? (in_data_r & in_mask_cur) : aes_xored_out;

    // Constant-time 128-bit tag difference check (single-cycle full reduction)
    wire [127:0] tag_xor  = tag_out ^ exp_tag_r;
    wire         tag_diff = |tag_xor;

    always @(posedge clk) begin
        if (!rst_n || zeroize) begin
            state         <= ST_IDLE;
            key_reg       <= 256'd0;
            iv_r          <= 96'd0;
            ctr_reg       <= 32'd0;
            ek_j0_reg     <= 128'd0;
            exp_tag_r     <= 128'd0;
            mode_dec_r    <= 1'b0;
            has_aad_r     <= 1'b0;
            has_data_r    <= 1'b0;
            aad_bits      <= 64'd0;
            data_bits     <= 64'd0;
            in_data_r     <= 128'd0;
            in_keep_r     <= 16'd0;
            last_beat_r   <= 1'b0;
            pending_out   <= 128'd0;
            pending_keep  <= 16'd0;
            pending_last  <= 1'b0;
            pending_valid <= 1'b0;
            ghash_fin     <= 1'b0;
            aes_start     <= 1'b0;
            aes_block_in  <= 128'd0;
            ghash_init_h  <= 1'b0;
            ghash_h_in    <= 128'd0;
            ghash_clear_y <= 1'b0;
            ghash_start   <= 1'b0;
            ghash_block_in<= 128'd0;
            m_axis_tdata  <= 128'd0;
            m_axis_tkeep  <= 16'd0;
            m_axis_tlast  <= 1'b0;
            m_axis_tvalid <= 1'b0;
            tag_out       <= 128'd0;
            tag_valid     <= 1'b0;
            auth_ok       <= 1'b0;
            auth_fail     <= 1'b0;
            done          <= 1'b0;
        end else begin
            // Default 1-cycle strobes
            aes_start     <= 1'b0;
            ghash_init_h  <= 1'b0;
            ghash_clear_y <= 1'b0;
            ghash_start   <= 1'b0;
            done          <= 1'b0;

            // AXI-Stream Master output handshake & pending-beat promotion
            if (m_axis_tvalid && m_axis_tready) begin
                if (pending_valid) begin
                    m_axis_tdata  <= pending_out;
                    m_axis_tkeep  <= pending_keep;
                    m_axis_tlast  <= pending_last;
                    m_axis_tvalid <= 1'b1;
                    pending_valid <= 1'b0;
                end else begin
                    m_axis_tvalid <= 1'b0;
                end
            end else if (!m_axis_tvalid && pending_valid) begin
                m_axis_tdata  <= pending_out;
                m_axis_tkeep  <= pending_keep;
                m_axis_tlast  <= pending_last;
                m_axis_tvalid <= 1'b1;
                pending_valid <= 1'b0;
            end

            case (state)
                ST_IDLE: begin
                    if (start && ready) begin
                        key_reg       <= use_sec_key ? sec_key_val : ext_key;
                        iv_r          <= iv;
                        exp_tag_r     <= exp_tag;
                        mode_dec_r    <= mode_dec;
                        has_aad_r     <= has_aad;
                        has_data_r    <= has_data;
                        aad_bits      <= 64'd0;
                        data_bits     <= 64'd0;
                        tag_valid     <= 1'b0;
                        auth_ok       <= 1'b0;
                        auth_fail     <= 1'b0;
                        // Compute H = E_K(0^128) on next cycle (after key_reg latches)
                        aes_block_in  <= 128'd0;
                        aes_start     <= 1'b1;
                        state         <= ST_CALC_H;
                    end
                end

                ST_CALC_H: begin
                    if (aes_done) begin
                        ghash_h_in    <= aes_block_out;
                        ghash_init_h  <= 1'b1;
                        ghash_clear_y <= 1'b1;
                        // Compute E_K(J0), J0 = IV || 32'h0000_0001
                        aes_block_in  <= {iv_r, 32'h0000_0001};
                        aes_start     <= 1'b1;
                        state         <= ST_CALC_EKJ0;
                    end
                end

                ST_CALC_EKJ0: begin
                    if (aes_done) begin
                        ek_j0_reg <= aes_block_out;
                        ctr_reg   <= 32'h0000_0002; // ICB = inc32(J0)
                        if (has_aad_r) begin
                            state <= ST_AAD_WAIT;
                        end else if (has_data_r) begin
                            state <= ST_DATA_WAIT;
                        end else begin
                            state <= ST_LEN_START;
                        end
                    end
                end

                ST_AAD_WAIT: begin
                    if (s_axis_tvalid && s_axis_tready) begin
                        aad_bits       <= aad_bits + {56'd0, keep_to_bits(s_axis_tkeep)};
                        last_beat_r    <= s_axis_tlast;
                        ghash_block_in <= s_axis_tdata & keep_to_mask(s_axis_tkeep);
                        ghash_start    <= 1'b1;
                        state          <= ST_AAD_GHASH;
                    end
                end

                ST_AAD_GHASH: begin
                    if (ghash_done) begin
                        if (last_beat_r) begin
                            state <= has_data_r ? ST_DATA_WAIT : ST_LEN_START;
                        end else begin
                            state <= ST_AAD_WAIT;
                        end
                    end
                end

                ST_DATA_WAIT: begin
                    if (s_axis_tvalid && s_axis_tready) begin
                        in_data_r    <= s_axis_tdata;
                        in_keep_r    <= s_axis_tkeep;
                        last_beat_r  <= s_axis_tlast;
                        data_bits    <= data_bits + {56'd0, keep_to_bits(s_axis_tkeep)};
                        aes_block_in <= {iv_r, ctr_reg};
                        aes_start    <= 1'b1;
                        ctr_reg      <= ctr_reg + 32'd1; // SP 800-38D inc32
                        state        <= ST_DATA_AES;
                    end
                end

                ST_DATA_AES: begin
                    if (aes_done) begin
                        // Stage output beat (or emit immediately if m_axis is ready/empty)
                        if (!m_axis_tvalid || m_axis_tready) begin
                            m_axis_tdata  <= aes_xored_out;
                            m_axis_tkeep  <= in_keep_r;
                            m_axis_tlast  <= last_beat_r;
                            m_axis_tvalid <= 1'b1;
                            pending_valid <= 1'b0;
                        end else begin
                            pending_out   <= aes_xored_out;
                            pending_keep  <= in_keep_r;
                            pending_last  <= last_beat_r;
                            pending_valid <= 1'b1;
                        end
                        ghash_block_in <= ct_for_ghash;
                        ghash_start    <= 1'b1;
                        ghash_fin      <= 1'b0;
                        state          <= ST_DATA_GHASH;
                    end
                end

                ST_DATA_GHASH: begin
                    if (ghash_done) begin
                        ghash_fin <= 1'b1;
                    end
                    if ((ghash_fin || ghash_done) && !pending_valid) begin
                        ghash_fin <= 1'b0;
                        if (last_beat_r) begin
                            state <= ST_LEN_START;
                        end else begin
                            state <= ST_DATA_WAIT;
                        end
                    end
                end

                ST_LEN_START: begin
                    ghash_block_in <= {aad_bits, data_bits};
                    ghash_start    <= 1'b1;
                    state          <= ST_LEN_GHASH;
                end

                ST_LEN_GHASH: begin
                    if (ghash_done) begin
                        tag_out <= ghash_y_out ^ ek_j0_reg;
                        state   <= ST_DRAIN_OUT;
                    end
                end

                ST_DRAIN_OUT: begin
                    if (!m_axis_tvalid || m_axis_tready) begin
                        state <= ST_FINALIZE;
                    end
                end

                ST_FINALIZE: begin
                    tag_valid <= 1'b1;
                    auth_ok   <= mode_dec_r ? ~tag_diff : 1'b0;
                    auth_fail <= mode_dec_r ?  tag_diff : 1'b0;
                    done      <= 1'b1;
                    state     <= ST_IDLE;
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end
endmodule
`default_nettype wire
