`timescale 1ns/1ps
`default_nettype none
// Unified BRAM-based NIST FIPS 204 ML-DSA-87 Hardware Core (KeyGen, Sign, Verify, Zeroize).
//
// Target: Digilent Basys 3 (xc7a35tcpg236-1) @ 100 MHz.
//   - poly_mem: 16384 x 24-bit synchronous TDP BRAM (64 poly slots, 12 BRAM36)
//   - byte_mem: 16384 x 8-bit synchronous TDP BRAM (16 KB, 4 BRAM36)
//   - Shares single keccak_sponge, mldsa_ntt_core (2 DSP48E1 Solinas), mldsa_aux (0 DSP),
//     mldsa_sampler, and mldsa_codec.
//   - Full hardware rejection loop in Sign (kappa = 0, 7, 14, ...) with cached s1_hat/s2_hat/t0_hat.
//   - Supports Pure ML-DSA (0x00 || len(ctx) || ctx || M) and Internal ML-DSA (raw M').
//   - Automatic parallel dual-port BRAM + Keccak zeroization after every op or on abort/OP_ZEROIZE.
module mldsa87_unified_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [1:0]  op,          // 0:KEYGEN, 1:SIGN, 2:VERIFY, 3:ZEROIZE
    input  wire        pure_mode,   // 1:Pure ML-DSA (0x00||ctx_len||ctx||M), 0:Internal (M')
    input  wire [7:0]  ctx_len,     // 0..255
    input  wire [12:0] msg_len,     // 0..5120
    input  wire        abort,       // Synchronous abort -> immediate full parallel zeroize

    output wire        busy,
    output reg         done,
    output reg         verify_ok,
    output reg         zeroized,

    // Byte input stream
    input  wire        in_valid,
    input  wire [7:0]  in_data,
    output wire        in_ready,

    // Byte output stream (with public vs secret channel tag)
    output wire        out_valid,
    output wire [7:0]  out_data,
    output wire        out_is_secret,
    input  wire        out_ready
);
    // Operations
    localparam [1:0] OP_KEYGEN  = 2'd0;
    localparam [1:0] OP_SIGN    = 2'd1;
    localparam [1:0] OP_VERIFY  = 2'd2;
    localparam [1:0] OP_ZEROIZE = 2'd3;

    // Polynomial BRAM slots (64 slots x 256 coeffs)
    localparam [5:0] SLOT_S1   = 6'd0;   // 0..6   (7)
    localparam [5:0] SLOT_S2   = 6'd7;   // 7..14  (8)
    localparam [5:0] SLOT_T0   = 6'd15;  // 15..22 (8)
    localparam [5:0] SLOT_W    = 6'd23;  // 23..30 (8)
    localparam [5:0] SLOT_Y    = 6'd31;  // 31..37 (7)
    localparam [5:0] SLOT_H    = 6'd38;  // 38..45 (8)
    localparam [5:0] SLOT_Z    = 6'd46;  // 46..52 (7)
    localparam [5:0] SLOT_CHAT = 6'd53;  // 1
    localparam [5:0] SLOT_AIJ  = 6'd54;  // 1
    localparam [5:0] SLOT_ACC  = 6'd55;  // 1
    localparam [5:0] SLOT_TMP1 = 6'd56;  // 1
    localparam [5:0] SLOT_TMP2 = 6'd57;  // 1

    // Byte BRAM fixed addresses (16384 B)
    localparam [13:0] ADDR_SK         = 14'd0;      // 4896 B (rho@0, K@32, tr@64, s1@128, s2@800, t0@1568)
    localparam [13:0] ADDR_PK_VER     = 14'd0;      // 2592 B (rho@0, t1@32) in VERIFY
    localparam [13:0] ADDR_PK_OUT     = 14'd4896;   // 2592 B (rho@4896, t1@4928) in KEYGEN
    localparam [13:0] ADDR_SIG        = 14'd4896;   // 4627 B (c_tilde@4896, z@4960, h@9440)
    localparam [13:0] ADDR_W1         = 14'd9536;   // 1024 B
    localparam [13:0] ADDR_XI         = 14'd10560;  // 32 B (xi or rnd)
    localparam [13:0] ADDR_RHOP       = 14'd10592;  // 64 B (rho' or rho'')
    localparam [13:0] ADDR_MU         = 14'd10656;  // 64 B
    localparam [13:0] ADDR_CTILDE_CHK = 14'd10720;  // 64 B
    localparam [13:0] ADDR_TR_VER     = 14'd10784;  // 64 B
    localparam [13:0] ADDR_CTX        = 14'd11008;  // 256 B
    localparam [13:0] ADDR_MSG        = 14'd11264;  // 5120 B

    // Bounds
    localparam [22:0] BOUND_Z   = 23'd524168; // gamma1 - beta = 524288 - 120
    localparam [22:0] BOUND_R0  = 23'd261768; // gamma2 - beta = 261888 - 120
    localparam [22:0] BOUND_CT0 = 23'd261888; // gamma2

    // Sub-engine modes
    localparam [2:0] NTT_FWD = 3'd0, NTT_INV = 3'd1, NTT_PWMUL = 3'd2, NTT_PWMAC = 3'd3;
    localparam [2:0] NTT_ADD = 3'd4, NTT_SUB = 3'd5, NTT_SHD   = 3'd6, NTT_NEG   = 3'd7;

    localparam [2:0] AUX_P2R = 3'd0, AUX_W1 = 3'd1, AUX_R0N = 3'd2, AUX_NORM = 3'd3;
    localparam [2:0] AUX_MH  = 3'd4, AUX_UH = 3'd5;

    localparam [1:0] SAMP_NTT = 2'd0, SAMP_ETA = 2'd1, SAMP_MASK = 2'd2, SAMP_BALL = 2'd3;

    localparam [3:0] CD_PT1 = 4'd0, CD_UT1 = 4'd1, CD_PT0 = 4'd2, CD_UT0 = 4'd3;
    localparam [3:0] CD_PET = 4'd4, CD_UET = 4'd5, CD_PW1 = 4'd6, CD_PZ  = 4'd7;
    localparam [3:0] CD_UZ  = 4'd8, CD_PH  = 4'd9, CD_UH  = 4'd10;

    // Memory ownership
    localparam [2:0] OWN_CORE  = 3'd0;
    localparam [2:0] OWN_NTT   = 3'd1;
    localparam [2:0] OWN_AUX   = 3'd2;
    localparam [2:0] OWN_SAMP  = 3'd3;
    localparam [2:0] OWN_CODEC = 3'd4;
    localparam [2:0] OWN_ZERO  = 3'd5;

    // -------------------------------------------------------------------------
    // Top-level FSM states
    // -------------------------------------------------------------------------
    localparam [6:0]
        ST_IDLE           = 7'd0,
        ST_LOAD_IN        = 7'd1,
        // Shared helper subroutines (return to `ret_state`)
        ST_SUB_HASH_ABS   = 7'd2,
        ST_SUB_HASH_SQZ   = 7'd3,
        ST_SUB_WAIT_NTT   = 7'd4,
        ST_SUB_WAIT_AUX   = 7'd5,
        ST_SUB_WAIT_CODEC = 7'd6,
        ST_SUB_SAMP_FEED  = 7'd7,
        ST_SUB_SAMP_WAIT  = 7'd8,
        ST_SUB_POLY_COPY  = 7'd9,
        ST_SUB_MU_FEED    = 7'd10,
        ST_SUB_RHOPP_FEED = 7'd11,
        // KeyGen states
        ST_KG_EXPAND      = 7'd20,
        ST_KG_COPY_RHO    = 7'd21,
        ST_KG_S1_SAMP     = 7'd22,
        ST_KG_S1_PACK     = 7'd23,
        ST_KG_S1_NTT      = 7'd24,
        ST_KG_S2_SAMP     = 7'd25,
        ST_KG_S2_PACK     = 7'd26,
        ST_KG_MAT_A       = 7'd27,
        ST_KG_MAT_MAC     = 7'd28,
        ST_KG_MAT_INTT    = 7'd29,
        ST_KG_MAT_ADD_S2  = 7'd30,
        ST_KG_MAT_P2R     = 7'd31,
        ST_KG_MAT_PT1     = 7'd32,
        ST_KG_MAT_PT0     = 7'd33,
        ST_KG_TR          = 7'd34,
        // Sign states
        ST_SG_UNP_S1      = 7'd40,
        ST_SG_NTT_S1      = 7'd41,
        ST_SG_UNP_S2      = 7'd42,
        ST_SG_NTT_S2      = 7'd43,
        ST_SG_UNP_T0      = 7'd44,
        ST_SG_NTT_T0      = 7'd45,
        ST_SG_MU          = 7'd46,
        ST_SG_RHOPP       = 7'd47,
        ST_SG_LOOP_Y      = 7'd48,
        ST_SG_COPY_Y      = 7'd49,
        ST_SG_NTT_Y       = 7'd50,
        ST_SG_AY_A        = 7'd51,
        ST_SG_AY_MAC      = 7'd52,
        ST_SG_W_INTT      = 7'd53,
        ST_SG_W_DEC       = 7'd54,
        ST_SG_W_PW1       = 7'd55,
        ST_SG_CTILDE      = 7'd56,
        ST_SG_BALL        = 7'd57,
        ST_SG_BALL_NTT    = 7'd58,
        ST_SG_CS1_MUL     = 7'd59,
        ST_SG_CS1_INTT    = 7'd60,
        ST_SG_Z_ADD       = 7'd61,
        ST_SG_Z_NORM      = 7'd62,
        ST_SG_Z_CHK       = 7'd63,
        ST_SG_CS2_MUL     = 7'd64,
        ST_SG_CS2_INTT    = 7'd65,
        ST_SG_WCS2_SUB    = 7'd66,
        ST_SG_R0_NORM     = 7'd67,
        ST_SG_R0_CHK      = 7'd68,
        ST_SG_CT0_MUL     = 7'd69,
        ST_SG_CT0_INTT    = 7'd70,
        ST_SG_CT0_NORM    = 7'd71,
        ST_SG_CT0_CHK     = 7'd72,
        ST_SG_H_ADD       = 7'd73,
        ST_SG_H_NEG       = 7'd74,
        ST_SG_H_MAKE      = 7'd75,
        ST_SG_H_CHK       = 7'd76,
        ST_SG_PACK_Z      = 7'd77,
        ST_SG_PACK_H      = 7'd78,
        // Verify states
        ST_VR_UNP_H       = 7'd80,
        ST_VR_CHK_H       = 7'd81,
        ST_VR_UNP_Z       = 7'd82,
        ST_VR_Z_NORM      = 7'd83,
        ST_VR_Z_CHK       = 7'd84,
        ST_VR_Z_NTT       = 7'd85,
        ST_VR_TR          = 7'd86,
        ST_VR_MU          = 7'd87,
        ST_VR_BALL        = 7'd88,
        ST_VR_BALL_NTT    = 7'd89,
        ST_VR_AZ_A        = 7'd90,
        ST_VR_AZ_MAC      = 7'd91,
        ST_VR_UT1         = 7'd92,
        ST_VR_SHD         = 7'd93,
        ST_VR_T1_NTT      = 7'd94,
        ST_VR_CT1_MUL     = 7'd95,
        ST_VR_W_SUB       = 7'd96,
        ST_VR_W_INTT      = 7'd97,
        ST_VR_UH          = 7'd98,
        ST_VR_PW1         = 7'd99,
        ST_VR_CTILDE      = 7'd100,
        ST_VR_CMP         = 7'd101,
        // Stream out & Parallel Zeroize
        ST_STREAM_OUT     = 7'd110,
        ST_ZEROIZE        = 7'd111;

    reg [6:0]  state, ret_state;
    reg [1:0]  op_r;
    reg        pure_r;
    reg [7:0]  ctx_len_r;
    reg [12:0] msg_len_r;
    reg [2:0]  p_owner, b_owner;

    // Loop & stream counters
    reg [3:0]  loop_i, loop_j;
    reg [15:0] kappa;
    reg [13:0] ptr_a, ptr_b, len_left;
    reg [1:0]  in_seg;       // multi-segment input loader
    reg [1:0]  out_seg;      // KeyGen 2-segment output (pk then sk)
    reg        out_prefetch;
    reg        out_buf_v;
    reg [7:0]  out_buf_d;
    reg        out_sec_r;

    // Keccak helper regs
    reg        k_abort, k_start;
    reg [1:0]  k_mode;
    reg [31:0] k_mlen, k_xlen;
    reg        k_in_v;
    reg [7:0]  k_in_d;
    wire       k_sready, k_busy, k_in_r, k_out_v, k_done;
    wire [7:0] k_out_d;
    reg        k_out_r_core;

    // Multi-segment Keccak absorb helper
    reg [2:0]  h_seg;
    reg [13:0] h_ptr, h_left;
    reg [13:0] h_sqz_dst, h_sqz_left;
    reg        h_rd_pending;
    reg        h_use_suffix;
    reg [7:0]  h_suf0, h_suf1;
    reg [1:0]  h_suf_len, h_suf_idx;
    reg        h_is_ctilde; // 1 = absorb MU_BUF(64) + W1_BUF(1024)

    // Sub-engine control regs
    reg        ntt_start;
    reg [2:0]  ntt_mode;
    reg [5:0]  ntt_dst, ntt_sa, ntt_sb;
    wire       ntt_busy, ntt_done;

    reg        aux_start;
    reg [2:0]  aux_mode;
    reg [5:0]  aux_sa, aux_sb, aux_da, aux_db;
    reg [22:0] aux_bound;
    reg        aux_clr;
    wire       aux_busy, aux_done, aux_nfail;
    wire [10:0] aux_hcnt;

    reg        samp_start;
    reg [1:0]  samp_mode;
    reg [5:0]  samp_dst;
    wire       samp_busy, samp_done, samp_sready;

    reg        cd_start;
    reg [3:0]  cd_mode;
    reg [5:0]  cd_slot;
    reg [13:0] cd_base;
    wire       cd_busy, cd_done, cd_herr;

    // Poly copy & Verify compare & Zeroize regs
    reg [5:0]  cp_src, cp_dst;
    reg [8:0]  cp_idx;
    reg        cp_rd_v;
    reg [7:0]  cp_wr_idx;

    reg [6:0]  cmp_idx;
    reg        cmp_rd_v;
    reg [7:0]  cmp_diff;

    reg [12:0] zero_cnt;

    // Sub-engine BRAM wires
    wire        ntt_pa_en, ntt_pa_we, ntt_pb_en, ntt_pb_we;
    wire [13:0] ntt_pa_addr, ntt_pb_addr;
    wire [23:0] ntt_pa_din, ntt_pb_din;

    wire        aux_pa_en, aux_pa_we, aux_pb_en, aux_pb_we;
    wire [13:0] aux_pa_addr, aux_pb_addr;
    wire [23:0] aux_pa_din, aux_pb_din;

    wire        samp_pa_en, samp_pa_we, samp_pb_en, samp_pb_we;
    wire [13:0] samp_pa_addr, samp_pb_addr;
    wire [23:0] samp_pa_din, samp_pb_din;

    wire        cd_p_en, cd_p_we, cd_b_en, cd_b_we;
    wire [13:0] cd_p_addr, cd_b_addr;
    wire [23:0] cd_p_din;
    wire [7:0]  cd_b_din;

    // Core BRAM request signals
    reg         c_pa_en, c_pa_we, c_pb_en, c_pb_we;
    reg  [13:0] c_pa_addr, c_pb_addr;
    reg  [23:0] c_pa_din, c_pb_din;

    reg         c_ba_en, c_ba_we, c_bb_en, c_bb_we;
    reg  [13:0] c_ba_addr, c_bb_addr;
    reg  [7:0]  c_ba_din, c_bb_din;

    // Muxed BRAM ports
    reg         pm_en_a, pm_we_a, pm_en_b, pm_we_b;
    reg  [13:0] pm_addr_a, pm_addr_b;
    reg  [23:0] pm_din_a, pm_din_b;
    wire [23:0] pm_dout_a, pm_dout_b;

    reg         bm_en_a, bm_we_a, bm_en_b, bm_we_b;
    reg  [13:0] bm_addr_a, bm_addr_b;
    reg  [7:0]  bm_din_a, bm_din_b;
    wire [7:0]  bm_dout_a, bm_dout_b;

    // -------------------------------------------------------------------------
    // BRAM & Sub-Engine Instantiations
    // -------------------------------------------------------------------------
    dp_bram_sync #(.DEPTH(16384), .ADDR_W(14), .DATA_W(24)) u_poly_mem (
        .clk(clk),
        .en_a(pm_en_a), .we_a(pm_we_a), .addr_a(pm_addr_a), .din_a(pm_din_a), .dout_a(pm_dout_a),
        .en_b(pm_en_b), .we_b(pm_we_b), .addr_b(pm_addr_b), .din_b(pm_din_b), .dout_b(pm_dout_b)
    );

    dp_bram_sync #(.DEPTH(16384), .ADDR_W(14), .DATA_W(8)) u_byte_mem (
        .clk(clk),
        .en_a(bm_en_a), .we_a(bm_we_a), .addr_a(bm_addr_a), .din_a(bm_din_a), .dout_a(bm_dout_a),
        .en_b(bm_en_b), .we_b(bm_we_b), .addr_b(bm_addr_b), .din_b(bm_din_b), .dout_b(bm_dout_b)
    );

    wire k_out_ready_mux = (p_owner == OWN_SAMP) ? samp_sready : k_out_r_core;

    keccak_sponge u_keccak (
        .clk(clk), .rst_n(rst_n), .abort(k_abort), .start(k_start),
        .mode(k_mode), .msg_len(k_mlen), .xof_len(k_xlen),
        .start_ready(k_sready), .busy(k_busy),
        .in_valid(k_in_v), .in_data(k_in_d), .in_ready(k_in_r),
        .out_valid(k_out_v), .out_data(k_out_d), .out_ready(k_out_ready_mux),
        .done(k_done)
    );

    mldsa_ntt_core u_ntt (
        .clk(clk), .rst_n(rst_n), .start(ntt_start), .mode(ntt_mode),
        .dst_slot(ntt_dst), .src_a_slot(ntt_sa), .src_b_slot(ntt_sb),
        .busy(ntt_busy), .done(ntt_done),
        .pa_en(ntt_pa_en), .pa_we(ntt_pa_we), .pa_addr(ntt_pa_addr), .pa_din(ntt_pa_din), .pa_dout(pm_dout_a),
        .pb_en(ntt_pb_en), .pb_we(ntt_pb_we), .pb_addr(ntt_pb_addr), .pb_din(ntt_pb_din), .pb_dout(pm_dout_b)
    );

    mldsa_aux u_aux (
        .clk(clk), .rst_n(rst_n), .start(aux_start), .mode(aux_mode),
        .src_a_slot(aux_sa), .src_b_slot(aux_sb), .dst_a_slot(aux_da), .dst_b_slot(aux_db),
        .norm_bound(aux_bound), .clear_flags(aux_clr),
        .busy(aux_busy), .done(aux_done), .norm_fail(aux_nfail), .hint_count(aux_hcnt),
        .pa_en(aux_pa_en), .pa_we(aux_pa_we), .pa_addr(aux_pa_addr), .pa_din(aux_pa_din), .pa_dout(pm_dout_a),
        .pb_en(aux_pb_en), .pb_we(aux_pb_we), .pb_addr(aux_pb_addr), .pb_din(aux_pb_din), .pb_dout(pm_dout_b)
    );

    mldsa_sampler u_sampler (
        .clk(clk), .rst_n(rst_n), .start(samp_start), .mode(samp_mode), .dst_slot(samp_dst),
        .busy(samp_busy), .done(samp_done),
        .s_valid(k_out_v), .s_data(k_out_d), .s_ready(samp_sready),
        .pa_en(samp_pa_en), .pa_we(samp_pa_we), .pa_addr(samp_pa_addr), .pa_din(samp_pa_din), .pa_dout(pm_dout_a),
        .pb_en(samp_pb_en), .pb_we(samp_pb_we), .pb_addr(samp_pb_addr), .pb_din(samp_pb_din)
    );

    mldsa_codec u_codec (
        .clk(clk), .rst_n(rst_n), .start(cd_start), .mode(cd_mode),
        .poly_slot(cd_slot), .byte_base(cd_base),
        .busy(cd_busy), .done(cd_done), .hint_err(cd_herr),
        .p_en(cd_p_en), .p_we(cd_p_we), .p_addr(cd_p_addr), .p_din(cd_p_din), .p_dout(pm_dout_a),
        .b_en(cd_b_en), .b_we(cd_b_we), .b_addr(cd_b_addr), .b_din(cd_b_din), .b_dout(bm_dout_a)
    );

    // -------------------------------------------------------------------------
    // BRAM Multiplexers
    // -------------------------------------------------------------------------
    always @(*) begin
        pm_en_a   = 1'b0; pm_we_a   = 1'b0; pm_addr_a = 14'd0; pm_din_a = 24'd0;
        pm_en_b   = 1'b0; pm_we_b   = 1'b0; pm_addr_b = 14'd0; pm_din_b = 24'd0;
        case (p_owner)
            OWN_NTT: begin
                pm_en_a = ntt_pa_en; pm_we_a = ntt_pa_we; pm_addr_a = ntt_pa_addr; pm_din_a = ntt_pa_din;
                pm_en_b = ntt_pb_en; pm_we_b = ntt_pb_we; pm_addr_b = ntt_pb_addr; pm_din_b = ntt_pb_din;
            end
            OWN_AUX: begin
                pm_en_a = aux_pa_en; pm_we_a = aux_pa_we; pm_addr_a = aux_pa_addr; pm_din_a = aux_pa_din;
                pm_en_b = aux_pb_en; pm_we_b = aux_pb_we; pm_addr_b = aux_pb_addr; pm_din_b = aux_pb_din;
            end
            OWN_SAMP: begin
                pm_en_a = samp_pa_en; pm_we_a = samp_pa_we; pm_addr_a = samp_pa_addr; pm_din_a = samp_pa_din;
                pm_en_b = samp_pb_en; pm_we_b = samp_pb_we; pm_addr_b = samp_pb_addr; pm_din_b = samp_pb_din;
            end
            OWN_CODEC: begin
                pm_en_a = cd_p_en; pm_we_a = cd_p_we; pm_addr_a = cd_p_addr; pm_din_a = cd_p_din;
            end
            OWN_ZERO: begin
                pm_en_a = 1'b1; pm_we_a = 1'b1; pm_addr_a = {1'b0, zero_cnt}; pm_din_a = 24'd0;
                pm_en_b = 1'b1; pm_we_b = 1'b1; pm_addr_b = {1'b1, zero_cnt}; pm_din_b = 24'd0;
            end
            default: begin
                pm_en_a = c_pa_en; pm_we_a = c_pa_we; pm_addr_a = c_pa_addr; pm_din_a = c_pa_din;
                pm_en_b = c_pb_en; pm_we_b = c_pb_we; pm_addr_b = c_pb_addr; pm_din_b = c_pb_din;
            end
        endcase
    end

    always @(*) begin
        bm_en_a   = 1'b0; bm_we_a   = 1'b0; bm_addr_a = 14'd0; bm_din_a = 8'd0;
        bm_en_b   = 1'b0; bm_we_b   = 1'b0; bm_addr_b = 14'd0; bm_din_b = 8'd0;
        case (b_owner)
            OWN_CODEC: begin
                bm_en_a = cd_b_en; bm_we_a = cd_b_we; bm_addr_a = cd_b_addr; bm_din_a = cd_b_din;
            end
            OWN_ZERO: begin
                bm_en_a = 1'b1; bm_we_a = 1'b1; bm_addr_a = {1'b0, zero_cnt}; bm_din_a = 8'd0;
                bm_en_b = 1'b1; bm_we_b = 1'b1; bm_addr_b = {1'b1, zero_cnt}; bm_din_b = 8'd0;
            end
            default: begin
                bm_en_a = c_ba_en; bm_we_a = c_ba_we; bm_addr_a = c_ba_addr; bm_din_a = c_ba_din;
                bm_en_b = c_bb_en; bm_we_b = c_bb_we; bm_addr_b = c_bb_addr; bm_din_b = c_bb_din;
            end
        endcase
    end

    // External stream wires
    assign busy          = (state != ST_IDLE);
    assign in_ready      = (state == ST_LOAD_IN);
    assign out_valid     = (state == ST_STREAM_OUT) && out_buf_v;
    assign out_data      = out_buf_d;
    assign out_is_secret = out_sec_r;

    // -------------------------------------------------------------------------
    // Core combinational BRAM access (when p_owner / b_owner == OWN_CORE)
    // -------------------------------------------------------------------------
    always @(*) begin
        c_pa_en = 1'b0; c_pa_we = 1'b0; c_pa_addr = 14'd0; c_pa_din = 24'd0;
        c_pb_en = 1'b0; c_pb_we = 1'b0; c_pb_addr = 14'd0; c_pb_din = 24'd0;
        c_ba_en = 1'b0; c_ba_we = 1'b0; c_ba_addr = 14'd0; c_ba_din = 8'd0;
        c_bb_en = 1'b0; c_bb_we = 1'b0; c_bb_addr = 14'd0; c_bb_din = 8'd0;
        k_in_v       = 1'b0;
        k_in_d       = 8'd0;
        k_out_r_core = 1'b0;

        case (state)
            ST_LOAD_IN: begin
                if (in_valid) begin
                    c_ba_en   = 1'b1;
                    c_ba_we   = 1'b1;
                    c_ba_addr = ptr_a;
                    c_ba_din  = in_data;
                end
            end

            ST_KG_COPY_RHO: begin
                if (len_left > 14'd0) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = ptr_a;
                end
                if (h_rd_pending) begin
                    c_bb_en   = 1'b1;
                    c_bb_we   = 1'b1;
                    c_bb_addr = ptr_b;
                    c_bb_din  = bm_dout_a;
                end
            end

            ST_SUB_POLY_COPY: begin
                if (cp_idx < 9'd256) begin
                    c_pa_en   = 1'b1;
                    c_pa_addr = {cp_src, cp_idx[7:0]};
                end
                if (cp_rd_v) begin
                    c_pb_en   = 1'b1;
                    c_pb_we   = 1'b1;
                    c_pb_addr = {cp_dst, cp_wr_idx};
                    c_pb_din  = pm_dout_a;
                end
            end

            ST_SUB_HASH_ABS, ST_SUB_SAMP_FEED: begin
                if (h_rd_pending) begin
                    if (k_in_r) begin
                        k_in_v = 1'b1;
                        k_in_d = bm_dout_a;
                    end
                end else if (h_left > 14'd0) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = h_ptr;
                end else if (h_use_suffix && h_suf_idx < h_suf_len) begin
                    if (k_in_r) begin
                        k_in_v = 1'b1;
                        k_in_d = (h_suf_idx == 2'd0) ? h_suf0 : h_suf1;
                    end
                end
            end

            ST_SUB_HASH_SQZ: begin
                k_out_r_core = 1'b1;
                if (k_out_v) begin
                    c_ba_en   = 1'b1;
                    c_ba_we   = 1'b1;
                    c_ba_addr = h_sqz_dst;
                    c_ba_din  = k_out_d;
                end
            end

            ST_SUB_MU_FEED: begin
                if (h_seg == 3'd1) begin
                    // Pure ML-DSA domain prefix: byte 0 = 8'h00, byte 1 = ctx_len_r
                    if (k_in_r) begin
                        k_in_v = 1'b1;
                        k_in_d = (h_suf_idx == 2'd0) ? 8'h00 : ctx_len_r;
                    end
                end else if (h_rd_pending) begin
                    if (k_in_r) begin
                        k_in_v = 1'b1;
                        k_in_d = bm_dout_a;
                    end
                end else if (h_left > 14'd0) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = h_ptr;
                end
            end

            ST_SUB_RHOPP_FEED: begin
                if (h_rd_pending) begin
                    if (k_in_r) begin
                        k_in_v = 1'b1;
                        k_in_d = bm_dout_a;
                    end
                end else if (h_left > 14'd0) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = h_ptr;
                end
            end

            ST_VR_CMP: begin
                if (cmp_idx < 7'd64) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = ADDR_SIG + {7'd0, cmp_idx};
                    c_bb_en   = 1'b1;
                    c_bb_addr = ADDR_CTILDE_CHK + {7'd0, cmp_idx};
                end
            end

            ST_STREAM_OUT: begin
                if (!out_buf_v && !out_prefetch && len_left > 14'd0) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = ptr_a;
                end else if (out_buf_v && out_ready && len_left > 14'd0) begin
                    c_ba_en   = 1'b1;
                    c_ba_addr = ptr_a;
                end
            end

            default: ;
        endcase
    end

    // Helper address calculations (small constant multiplies for byte offsets)
    wire [13:0] j_x_96    = {4'd0, loop_j, 6'd0} + {5'd0, loop_j, 5'd0};
    wire [13:0] i_x_96    = {4'd0, loop_i, 6'd0} + {5'd0, loop_i, 5'd0};
    wire [13:0] i_x_128   = {3'd0, loop_i, 7'd0};
    wire [13:0] i_x_320   = {2'd0, loop_i, 8'd0} + {4'd0, loop_i, 6'd0};
    wire [13:0] i_x_416   = {2'd0, loop_i, 8'd0} + {3'd0, loop_i, 7'd0} + {5'd0, loop_i, 5'd0};
    wire [13:0] j_x_640   = {1'd0, loop_j, 9'd0} + {3'd0, loop_j, 7'd0};
    wire [15:0] kappa_j   = kappa + {12'd0, loop_j};

    wire [31:0] mu_total_len = 32'd64 + (pure_r ? (32'd2 + {24'd0, ctx_len_r}) : 32'd0) + {19'd0, msg_len_r};

    // -------------------------------------------------------------------------
    // Main Sequential FSM
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            state        <= ST_IDLE;
            ret_state    <= ST_IDLE;
            op_r         <= OP_KEYGEN;
            pure_r       <= 1'b1;
            ctx_len_r    <= 8'd0;
            msg_len_r    <= 13'd0;
            p_owner      <= OWN_CORE;
            b_owner      <= OWN_CORE;
            done         <= 1'b0;
            verify_ok    <= 1'b0;
            zeroized     <= 1'b0;
            loop_i       <= 4'd0;
            loop_j       <= 4'd0;
            kappa        <= 16'd0;
            ptr_a        <= 14'd0;
            ptr_b        <= 14'd0;
            len_left     <= 14'd0;
            in_seg       <= 2'd0;
            out_seg      <= 2'd0;
            out_prefetch <= 1'b0;
            out_buf_v    <= 1'b0;
            out_buf_d    <= 8'd0;
            out_sec_r    <= 1'b0;
            k_abort      <= 1'b0;
            k_start      <= 1'b0;
            k_mode       <= 2'd3;
            k_mlen       <= 32'd0;
            k_xlen       <= 32'd0;
            h_seg        <= 3'd0;
            h_ptr        <= 14'd0;
            h_left       <= 14'd0;
            h_sqz_dst    <= 14'd0;
            h_sqz_left   <= 14'd0;
            h_rd_pending <= 1'b0;
            h_use_suffix <= 1'b0;
            h_suf0       <= 8'd0;
            h_suf1       <= 8'd0;
            h_suf_len    <= 2'd0;
            h_suf_idx    <= 2'd0;
            h_is_ctilde  <= 1'b0;
            ntt_start    <= 1'b0;
            ntt_mode     <= 3'd0;
            ntt_dst      <= 6'd0;
            ntt_sa       <= 6'd0;
            ntt_sb       <= 6'd0;
            aux_start    <= 1'b0;
            aux_mode     <= 3'd0;
            aux_sa       <= 6'd0;
            aux_sb       <= 6'd0;
            aux_da       <= 6'd0;
            aux_db       <= 6'd0;
            aux_bound    <= 23'd0;
            aux_clr      <= 1'b0;
            samp_start   <= 1'b0;
            samp_mode    <= 2'd0;
            samp_dst     <= 6'd0;
            cd_start     <= 1'b0;
            cd_mode      <= 4'd0;
            cd_slot      <= 6'd0;
            cd_base      <= 14'd0;
            cp_src       <= 6'd0;
            cp_dst       <= 6'd0;
            cp_idx       <= 9'd0;
            cp_rd_v      <= 1'b0;
            cp_wr_idx    <= 8'd0;
            cmp_idx      <= 7'd0;
            cmp_rd_v     <= 1'b0;
            cmp_diff     <= 8'd0;
            zero_cnt     <= 13'd0;
        end else begin
            // Default single-cycle pulses
            done       <= 1'b0;
            k_abort    <= 1'b0;
            k_start    <= 1'b0;
            ntt_start  <= 1'b0;
            aux_start  <= 1'b0;
            samp_start <= 1'b0;
            cd_start   <= 1'b0;

            // Synchronous abort overrides any active state -> immediate full parallel zeroize
            if (abort && state != ST_IDLE && state != ST_ZEROIZE) begin
                k_abort   <= 1'b1;
                verify_ok <= 1'b0;
                p_owner   <= OWN_ZERO;
                b_owner   <= OWN_ZERO;
                zero_cnt  <= 13'd0;
                state     <= ST_ZEROIZE;
            end else case (state)

                // =============================================================
                // IDLE & INPUT LOADER
                // =============================================================
                ST_IDLE: if (start) begin
                    op_r      <= op;
                    pure_r    <= pure_mode;
                    ctx_len_r <= ctx_len;
                    msg_len_r <= msg_len;
                    verify_ok <= 1'b0;
                    zeroized  <= 1'b0;
                    p_owner   <= OWN_CORE;
                    b_owner   <= OWN_CORE;
                    in_seg    <= 2'd0;

                    case (op)
                        OP_KEYGEN: begin
                            ptr_a    <= ADDR_XI;
                            len_left <= 14'd32;
                            state    <= ST_LOAD_IN;
                        end
                        OP_SIGN: begin
                            ptr_a    <= ADDR_XI;   // 32 B rnd first
                            len_left <= 14'd32;
                            state    <= ST_LOAD_IN;
                        end
                        OP_VERIFY: begin
                            ptr_a    <= ADDR_PK_VER; // 2592 B pk first
                            len_left <= 14'd2592;
                            state    <= ST_LOAD_IN;
                        end
                        OP_ZEROIZE: begin
                            k_abort  <= 1'b1;
                            p_owner  <= OWN_ZERO;
                            b_owner  <= OWN_ZERO;
                            zero_cnt <= 13'd0;
                            state    <= ST_ZEROIZE;
                        end
                    endcase
                end

                ST_LOAD_IN: if (in_valid) begin
                    ptr_a <= ptr_a + 14'd1;
                    if (len_left == 14'd1) begin
                        case (op_r)
                            OP_KEYGEN: begin
                                state <= ST_KG_EXPAND;
                            end
                            OP_SIGN: begin
                                if (in_seg == 2'd0) begin
                                    in_seg   <= 2'd1;
                                    ptr_a    <= ADDR_SK;
                                    len_left <= 14'd4896;
                                end else if (in_seg == 2'd1) begin
                                    if (ctx_len_r != 8'd0) begin
                                        in_seg   <= 2'd2;
                                        ptr_a    <= ADDR_CTX;
                                        len_left <= {6'd0, ctx_len_r};
                                    end else if (msg_len_r != 13'd0) begin
                                        in_seg   <= 2'd3;
                                        ptr_a    <= ADDR_MSG;
                                        len_left <= {1'b0, msg_len_r};
                                    end else begin
                                        loop_j <= 4'd0;
                                        state  <= ST_SG_UNP_S1;
                                    end
                                end else if (in_seg == 2'd2) begin
                                    if (msg_len_r != 13'd0) begin
                                        in_seg   <= 2'd3;
                                        ptr_a    <= ADDR_MSG;
                                        len_left <= {1'b0, msg_len_r};
                                    end else begin
                                        loop_j <= 4'd0;
                                        state  <= ST_SG_UNP_S1;
                                    end
                                end else begin
                                    loop_j <= 4'd0;
                                    state  <= ST_SG_UNP_S1;
                                end
                            end
                            OP_VERIFY: begin
                                if (in_seg == 2'd0) begin
                                    in_seg   <= 2'd1;
                                    ptr_a    <= ADDR_SIG;
                                    len_left <= 14'd4627;
                                end else if (in_seg == 2'd1) begin
                                    if (ctx_len_r != 8'd0) begin
                                        in_seg   <= 2'd2;
                                        ptr_a    <= ADDR_CTX;
                                        len_left <= {6'd0, ctx_len_r};
                                    end else if (msg_len_r != 13'd0) begin
                                        in_seg   <= 2'd3;
                                        ptr_a    <= ADDR_MSG;
                                        len_left <= {1'b0, msg_len_r};
                                    end else begin
                                        state <= ST_VR_UNP_H;
                                    end
                                end else if (in_seg == 2'd2) begin
                                    if (msg_len_r != 13'd0) begin
                                        in_seg   <= 2'd3;
                                        ptr_a    <= ADDR_MSG;
                                        len_left <= {1'b0, msg_len_r};
                                    end else begin
                                        state <= ST_VR_UNP_H;
                                    end
                                end else begin
                                    state <= ST_VR_UNP_H;
                                end
                            end
                            default: state <= ST_IDLE;
                        endcase
                    end else begin
                        len_left <= len_left - 14'd1;
                    end
                end

                // =============================================================
                // SHARED HELPER SUBROUTINES
                // =============================================================
                ST_SUB_HASH_ABS: begin
                    if (h_rd_pending) begin
                        if (k_in_r) begin
                            h_rd_pending <= 1'b0;
                            if (h_left == 14'd0) begin
                                if (h_is_ctilde) begin
                                    h_is_ctilde <= 1'b0;
                                    h_ptr       <= ADDR_W1;
                                    h_left      <= 14'd1024;
                                end else if (!h_use_suffix || h_suf_len == 2'd0) begin
                                    state <= ST_SUB_HASH_SQZ;
                                end
                            end
                        end
                    end else if (h_left > 14'd0) begin
                        h_ptr        <= h_ptr + 14'd1;
                        h_left       <= h_left - 14'd1;
                        h_rd_pending <= 1'b1;
                    end else if (h_use_suffix && h_suf_idx < h_suf_len) begin
                        if (k_in_r) begin
                            if (h_suf_idx + 2'd1 == h_suf_len) begin
                                h_suf_idx <= h_suf_len;
                                state     <= ST_SUB_HASH_SQZ;
                            end else begin
                                h_suf_idx <= h_suf_idx + 2'd1;
                            end
                        end
                    end else begin
                        state <= ST_SUB_HASH_SQZ;
                    end
                end

                ST_SUB_HASH_SQZ: begin
                    if (k_out_v) begin
                        h_sqz_dst <= h_sqz_dst + 14'd1;
                        if (h_sqz_left == 14'd1) begin
                            // Special handling for KeyGen 128B expand: split into rho(0..31), rho'(RHOP), K(32..63)
                            if (ret_state == ST_KG_COPY_RHO && h_seg == 3'd0) begin
                                h_seg      <= 3'd1;
                                h_sqz_dst  <= ADDR_RHOP;
                                h_sqz_left <= 14'd64;
                            end else if (ret_state == ST_KG_COPY_RHO && h_seg == 3'd1) begin
                                h_seg      <= 3'd2;
                                h_sqz_dst  <= 14'd32; // sk.K
                                h_sqz_left <= 14'd32;
                            end else begin
                                state <= ret_state;
                            end
                        end else begin
                            h_sqz_left <= h_sqz_left - 14'd1;
                        end
                    end
                end

                ST_SUB_SAMP_FEED: begin
                    if (h_rd_pending) begin
                        if (k_in_r) begin
                            h_rd_pending <= 1'b0;
                            if (h_left == 14'd0 && (!h_use_suffix || h_suf_len == 2'd0)) begin
                                p_owner    <= OWN_SAMP;
                                samp_start <= 1'b1;
                                state      <= ST_SUB_SAMP_WAIT;
                            end
                        end
                    end else if (h_left > 14'd0) begin
                        h_ptr        <= h_ptr + 14'd1;
                        h_left       <= h_left - 14'd1;
                        h_rd_pending <= 1'b1;
                    end else if (h_use_suffix && h_suf_idx < h_suf_len) begin
                        if (k_in_r) begin
                            if (h_suf_idx + 2'd1 == h_suf_len) begin
                                h_suf_idx  <= h_suf_len;
                                p_owner    <= OWN_SAMP;
                                samp_start <= 1'b1;
                                state      <= ST_SUB_SAMP_WAIT;
                            end else begin
                                h_suf_idx <= h_suf_idx + 2'd1;
                            end
                        end
                    end else begin
                        p_owner    <= OWN_SAMP;
                        samp_start <= 1'b1;
                        state      <= ST_SUB_SAMP_WAIT;
                    end
                end

                ST_SUB_SAMP_WAIT: begin
                    if (samp_done) begin
                        k_abort <= 1'b1;
                        p_owner <= OWN_CORE;
                        state   <= ret_state;
                    end
                end

                ST_SUB_WAIT_NTT: begin
                    if (ntt_done) begin
                        p_owner <= OWN_CORE;
                        state   <= ret_state;
                    end
                end

                ST_SUB_WAIT_AUX: begin
                    if (aux_done) begin
                        p_owner <= OWN_CORE;
                        state   <= ret_state;
                    end
                end

                ST_SUB_WAIT_CODEC: begin
                    if (cd_done) begin
                        p_owner <= OWN_CORE;
                        b_owner <= OWN_CORE;
                        state   <= ret_state;
                    end
                end

                ST_SUB_POLY_COPY: begin
                    cp_rd_v <= 1'b0;
                    if (cp_idx < 9'd256) begin
                        cp_rd_v   <= 1'b1;
                        cp_wr_idx <= cp_idx[7:0];
                        cp_idx    <= cp_idx + 9'd1;
                    end else if (!cp_rd_v) begin
                        state <= ret_state;
                    end
                end

                ST_SUB_MU_FEED: begin
                    // h_seg: 0=tr(64B), 1=pure_prefix(2B: 0x00, ctx_len), 2=ctx(ctx_len), 3=msg(msg_len)
                    if (h_seg == 3'd1) begin
                        if (k_in_r) begin
                            if (h_suf_idx == 2'd0) begin
                                h_suf_idx <= 2'd1;
                            end else begin
                                h_suf_idx <= 2'd0;
                                if (ctx_len_r != 8'd0) begin
                                    h_seg  <= 3'd2;
                                    h_ptr  <= ADDR_CTX;
                                    h_left <= {6'd0, ctx_len_r};
                                end else if (msg_len_r != 13'd0) begin
                                    h_seg  <= 3'd3;
                                    h_ptr  <= ADDR_MSG;
                                    h_left <= {1'b0, msg_len_r};
                                end else begin
                                    state <= ST_SUB_HASH_SQZ;
                                end
                            end
                        end
                    end else if (h_rd_pending) begin
                        if (k_in_r) begin
                            h_rd_pending <= 1'b0;
                            if (h_left == 14'd0) begin
                                if (h_seg == 3'd0) begin
                                    if (pure_r) begin
                                        h_seg     <= 3'd1;
                                        h_suf_idx <= 2'd0;
                                    end else if (msg_len_r != 13'd0) begin
                                        h_seg  <= 3'd3;
                                        h_ptr  <= ADDR_MSG;
                                        h_left <= {1'b0, msg_len_r};
                                    end else begin
                                        state <= ST_SUB_HASH_SQZ;
                                    end
                                end else if (h_seg == 3'd2) begin
                                    if (msg_len_r != 13'd0) begin
                                        h_seg  <= 3'd3;
                                        h_ptr  <= ADDR_MSG;
                                        h_left <= {1'b0, msg_len_r};
                                    end else begin
                                        state <= ST_SUB_HASH_SQZ;
                                    end
                                end else begin
                                    state <= ST_SUB_HASH_SQZ;
                                end
                            end
                        end
                    end else if (h_left > 14'd0) begin
                        h_ptr        <= h_ptr + 14'd1;
                        h_left       <= h_left - 14'd1;
                        h_rd_pending <= 1'b1;
                    end else begin
                        state <= ST_SUB_HASH_SQZ;
                    end
                end

                ST_SUB_RHOPP_FEED: begin
                    // h_seg: 0=K(32B @32), 1=rnd(32B @ADDR_XI), 2=mu(64B @ADDR_MU)
                    if (h_rd_pending) begin
                        if (k_in_r) begin
                            h_rd_pending <= 1'b0;
                            if (h_left == 14'd0) begin
                                if (h_seg == 3'd0) begin
                                    h_seg  <= 3'd1;
                                    h_ptr  <= ADDR_XI;
                                    h_left <= 14'd32;
                                end else if (h_seg == 3'd1) begin
                                    h_seg  <= 3'd2;
                                    h_ptr  <= ADDR_MU;
                                    h_left <= 14'd64;
                                end else begin
                                    state <= ST_SUB_HASH_SQZ;
                                end
                            end
                        end
                    end else if (h_left > 14'd0) begin
                        h_ptr        <= h_ptr + 14'd1;
                        h_left       <= h_left - 14'd1;
                        h_rd_pending <= 1'b1;
                    end else begin
                        state <= ST_SUB_HASH_SQZ;
                    end
                end

                // =============================================================
                // KEYGEN (FIPS 204 Algorithm 6)
                // =============================================================
                ST_KG_EXPAND: begin
                    // SHAKE256(xi || 8'd8 || 8'd7, 128) -> rho(0..31), rho'(RHOP), K(32..63)
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd34;
                    k_xlen       <= 32'd128;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_XI;
                    h_left       <= 14'd32;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= 8'd8; // K = 8
                    h_suf1       <= 8'd7; // L = 7
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    h_is_ctilde  <= 1'b0;
                    h_seg        <= 3'd0;
                    h_sqz_dst    <= 14'd0; // sk.rho
                    h_sqz_left   <= 14'd32;
                    ret_state    <= ST_KG_COPY_RHO;
                    ptr_a        <= 14'd0;
                    ptr_b        <= ADDR_PK_OUT;
                    len_left     <= 14'd32;
                    state        <= ST_SUB_HASH_ABS;
                end

                ST_KG_COPY_RHO: begin
                    // Copy 32B rho from byte_mem[0..31] to byte_mem[ADDR_PK_OUT..+31]
                    if (h_rd_pending)
                        ptr_b <= ptr_b + 14'd1;
                    if (len_left > 14'd0) begin
                        ptr_a        <= ptr_a + 14'd1;
                        len_left     <= len_left - 14'd1;
                        h_rd_pending <= 1'b1;
                    end else begin
                        h_rd_pending <= 1'b0;
                        if (!h_rd_pending) begin
                            loop_j <= 4'd0;
                            state  <= ST_KG_S1_SAMP;
                        end
                    end
                end

                ST_KG_S1_SAMP: if (k_sready) begin
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd66;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_RHOP;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= {4'd0, loop_j};
                    h_suf1       <= 8'd0;
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    samp_mode    <= SAMP_ETA;
                    samp_dst     <= SLOT_S1 + {2'd0, loop_j};
                    ret_state    <= ST_KG_S1_PACK;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_KG_S1_PACK: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PET;
                    cd_slot   <= SLOT_S1 + {2'd0, loop_j};
                    cd_base   <= 14'd128 + j_x_96;
                    cd_start  <= 1'b1;
                    ret_state <= ST_KG_S1_NTT;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_KG_S1_NTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_S1 + {2'd0, loop_j};
                    ntt_start <= 1'b1;
                    if (loop_j == 4'd6) begin
                        loop_i    <= 4'd0;
                        ret_state <= ST_KG_S2_SAMP;
                    end else begin
                        loop_j    <= loop_j + 4'd1;
                        ret_state <= ST_KG_S1_SAMP;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_KG_S2_SAMP: if (k_sready) begin
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd66;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_RHOP;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= 8'd7 + {4'd0, loop_i};
                    h_suf1       <= 8'd0;
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    samp_mode    <= SAMP_ETA;
                    samp_dst     <= SLOT_S2 + {2'd0, loop_i};
                    ret_state    <= ST_KG_S2_PACK;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_KG_S2_PACK: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PET;
                    cd_slot   <= SLOT_S2 + {2'd0, loop_i};
                    cd_base   <= 14'd800 + i_x_96;
                    cd_start  <= 1'b1;
                    if (loop_i == 4'd7) begin
                        loop_i    <= 4'd0;
                        loop_j    <= 4'd0;
                        ret_state <= ST_KG_MAT_A;
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        ret_state <= ST_KG_S2_SAMP;
                    end
                    state <= ST_SUB_WAIT_CODEC;
                end

                ST_KG_MAT_A: if (k_sready) begin
                    // RejNTTPoly(rho || s=loop_j || r=loop_i)
                    k_mode       <= 2'd2; // SHAKE128
                    k_mlen       <= 32'd34;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= 14'd0; // rho
                    h_left       <= 14'd32;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= {4'd0, loop_j};
                    h_suf1       <= {4'd0, loop_i};
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    samp_mode    <= SAMP_NTT;
                    samp_dst     <= SLOT_AIJ;
                    ret_state    <= ST_KG_MAT_MAC;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_KG_MAT_MAC: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= (loop_j == 4'd0) ? NTT_PWMUL : NTT_PWMAC;
                    ntt_dst   <= SLOT_ACC;
                    ntt_sa    <= SLOT_AIJ;
                    ntt_sb    <= SLOT_S1 + {2'd0, loop_j};
                    ntt_start <= 1'b1;
                    if (loop_j == 4'd6) begin
                        ret_state <= ST_KG_MAT_INTT;
                    end else begin
                        loop_j    <= loop_j + 4'd1;
                        ret_state <= ST_KG_MAT_A;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_KG_MAT_INTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_INV;
                    ntt_dst   <= SLOT_ACC;
                    ntt_start <= 1'b1;
                    ret_state <= ST_KG_MAT_ADD_S2;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_KG_MAT_ADD_S2: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_ADD;
                    ntt_dst   <= SLOT_ACC;
                    ntt_sa    <= SLOT_ACC;
                    ntt_sb    <= SLOT_S2 + {2'd0, loop_i};
                    ntt_start <= 1'b1;
                    ret_state <= ST_KG_MAT_P2R;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_KG_MAT_P2R: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_P2R;
                    aux_sa    <= SLOT_ACC;
                    aux_da    <= SLOT_TMP1; // t1[i]
                    aux_db    <= SLOT_TMP2; // t0[i]
                    aux_clr   <= 1'b0;
                    aux_start <= 1'b1;
                    ret_state <= ST_KG_MAT_PT1;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_KG_MAT_PT1: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PT1;
                    cd_slot   <= SLOT_TMP1;
                    cd_base   <= ADDR_PK_OUT + 14'd32 + i_x_320;
                    cd_start  <= 1'b1;
                    ret_state <= ST_KG_MAT_PT0;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_KG_MAT_PT0: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PT0;
                    cd_slot   <= SLOT_TMP2;
                    cd_base   <= 14'd1568 + i_x_416;
                    cd_start  <= 1'b1;
                    if (loop_i == 4'd7) begin
                        ret_state <= ST_KG_TR;
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        loop_j    <= 4'd0;
                        ret_state <= ST_KG_MAT_A;
                    end
                    state <= ST_SUB_WAIT_CODEC;
                end

                ST_KG_TR: if (k_sready) begin
                    // tr = SHAKE256(pk, 64) -> sk[64..127]
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd2592;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_PK_OUT;
                    h_left       <= 14'd2592;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b0;
                    h_is_ctilde  <= 1'b0;
                    h_seg        <= 3'd0;
                    h_sqz_dst    <= 14'd64;
                    h_sqz_left   <= 14'd64;
                    // After squeeze -> stream out pk (2592B) then sk (4896B)
                    out_seg      <= 2'd0;
                    ptr_a        <= ADDR_PK_OUT;
                    len_left     <= 14'd2592;
                    out_sec_r    <= 1'b0;
                    out_buf_v    <= 1'b0;
                    out_prefetch <= 1'b0;
                    ret_state    <= ST_STREAM_OUT;
                    state        <= ST_SUB_HASH_ABS;
                end

                // =============================================================
                // SIGN (FIPS 204 Algorithm 7 + Pure/Internal + Rejection Loop)
                // =============================================================
                ST_SG_UNP_S1: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_UET;
                    cd_slot   <= SLOT_S1 + {2'd0, loop_j};
                    cd_base   <= 14'd128 + j_x_96;
                    cd_start  <= 1'b1;
                    ret_state <= ST_SG_NTT_S1;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_SG_NTT_S1: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_S1 + {2'd0, loop_j};
                    ntt_start <= 1'b1;
                    if (loop_j == 4'd6) begin
                        loop_i    <= 4'd0;
                        ret_state <= ST_SG_UNP_S2;
                    end else begin
                        loop_j    <= loop_j + 4'd1;
                        ret_state <= ST_SG_UNP_S1;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_SG_UNP_S2: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_UET;
                    cd_slot   <= SLOT_S2 + {2'd0, loop_i};
                    cd_base   <= 14'd800 + i_x_96;
                    cd_start  <= 1'b1;
                    ret_state <= ST_SG_NTT_S2;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_SG_NTT_S2: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_S2 + {2'd0, loop_i};
                    ntt_start <= 1'b1;
                    if (loop_i == 4'd7) begin
                        loop_i    <= 4'd0;
                        ret_state <= ST_SG_UNP_T0;
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        ret_state <= ST_SG_UNP_S2;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_SG_UNP_T0: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_UT0;
                    cd_slot   <= SLOT_T0 + {2'd0, loop_i};
                    cd_base   <= 14'd1568 + i_x_416;
                    cd_start  <= 1'b1;
                    ret_state <= ST_SG_NTT_T0;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_SG_NTT_T0: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_T0 + {2'd0, loop_i};
                    ntt_start <= 1'b1;
                    if (loop_i == 4'd7) begin
                        ret_state <= ST_SG_MU;
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        ret_state <= ST_SG_UNP_T0;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_SG_MU: if (k_sready) begin
                    // mu = SHAKE256(sk.tr || M', 64) -> ADDR_MU
                    k_mode       <= 2'd3;
                    k_mlen       <= mu_total_len;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_seg        <= 3'd0;
                    h_ptr        <= 14'd64; // sk.tr
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_sqz_dst    <= ADDR_MU;
                    h_sqz_left   <= 14'd64;
                    ret_state    <= ST_SG_RHOPP;
                    state        <= ST_SUB_MU_FEED;
                end

                ST_SG_RHOPP: if (k_sready) begin
                    // rho'' = SHAKE256(K || rnd || mu, 64) -> ADDR_RHOP
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd128;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_seg        <= 3'd0;
                    h_ptr        <= 14'd32; // sk.K
                    h_left       <= 14'd32;
                    h_rd_pending <= 1'b0;
                    h_sqz_dst    <= ADDR_RHOP;
                    h_sqz_left   <= 14'd64;
                    kappa        <= 16'd0;
                    loop_j       <= 4'd0;
                    ret_state    <= ST_SG_LOOP_Y;
                    state        <= ST_SUB_RHOPP_FEED;
                end

                // --- Sign Rejection Loop Start ---
                ST_SG_LOOP_Y: if (k_sready) begin
                    // ExpandMask(rho'', kappa + loop_j) -> SLOT_Y + loop_j
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd66;
                    k_xlen       <= 32'd640;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_RHOP;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= kappa_j[7:0];
                    h_suf1       <= kappa_j[15:8];
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    samp_mode    <= SAMP_MASK;
                    samp_dst     <= SLOT_Y + {2'd0, loop_j};
                    ret_state    <= ST_SG_COPY_Y;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_SG_COPY_Y: begin
                    // Copy SLOT_Y + loop_j -> SLOT_TMP1 so SLOT_Y stays time-domain
                    cp_src    <= SLOT_Y + {2'd0, loop_j};
                    cp_dst    <= SLOT_TMP1;
                    cp_idx    <= 9'd0;
                    cp_rd_v   <= 1'b0;
                    ret_state <= ST_SG_NTT_Y;
                    state     <= ST_SUB_POLY_COPY;
                end

                ST_SG_NTT_Y: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    loop_i    <= 4'd0;
                    ret_state <= ST_SG_AY_A;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_AY_A: if (k_sready) begin
                    // A_hat[loop_i][loop_j] -> SLOT_AIJ
                    k_mode       <= 2'd2;
                    k_mlen       <= 32'd34;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= 14'd0; // sk.rho
                    h_left       <= 14'd32;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= {4'd0, loop_j};
                    h_suf1       <= {4'd0, loop_i};
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    samp_mode    <= SAMP_NTT;
                    samp_dst     <= SLOT_AIJ;
                    ret_state    <= ST_SG_AY_MAC;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_SG_AY_MAC: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= (loop_j == 4'd0) ? NTT_PWMUL : NTT_PWMAC;
                    ntt_dst   <= SLOT_W + {2'd0, loop_i};
                    ntt_sa    <= SLOT_AIJ;
                    ntt_sb    <= SLOT_TMP1; // y_hat[loop_j]
                    ntt_start <= 1'b1;
                    if (loop_i == 4'd7) begin
                        if (loop_j == 4'd6) begin
                            kappa     <= kappa + 16'd7;
                            loop_i    <= 4'd0;
                            ret_state <= ST_SG_W_INTT;
                        end else begin
                            loop_j    <= loop_j + 4'd1;
                            ret_state <= ST_SG_LOOP_Y;
                        end
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        ret_state <= ST_SG_AY_A;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_SG_W_INTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_INV;
                    ntt_dst   <= SLOT_W + {2'd0, loop_i};
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_W_DEC;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_W_DEC: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_W1;
                    aux_sa    <= SLOT_W + {2'd0, loop_i};
                    aux_da    <= SLOT_TMP1;
                    aux_clr   <= 1'b0;
                    aux_start <= 1'b1;
                    ret_state <= ST_SG_W_PW1;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_SG_W_PW1: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PW1;
                    cd_slot   <= SLOT_TMP1;
                    cd_base   <= ADDR_W1 + i_x_128;
                    cd_start  <= 1'b1;
                    if (loop_i == 4'd7) begin
                        ret_state <= ST_SG_CTILDE;
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        ret_state <= ST_SG_W_INTT;
                    end
                    state <= ST_SUB_WAIT_CODEC;
                end

                ST_SG_CTILDE: if (k_sready) begin
                    // c_tilde = SHAKE256(mu || W1_BUF, 64) -> ADDR_SIG[0..63]
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd1088;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_MU;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b0;
                    h_is_ctilde  <= 1'b1;
                    h_seg        <= 3'd0;
                    h_sqz_dst    <= ADDR_SIG;
                    h_sqz_left   <= 14'd64;
                    ret_state    <= ST_SG_BALL;
                    state        <= ST_SUB_HASH_ABS;
                end

                ST_SG_BALL: if (k_sready) begin
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd64;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_SIG;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b0;
                    samp_mode    <= SAMP_BALL;
                    samp_dst     <= SLOT_CHAT;
                    ret_state    <= ST_SG_BALL_NTT;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_SG_BALL_NTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_CHAT;
                    ntt_start <= 1'b1;
                    loop_j    <= 4'd0;
                    ret_state <= ST_SG_CS1_MUL;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_CS1_MUL: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_PWMUL;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_sa    <= SLOT_CHAT;
                    ntt_sb    <= SLOT_S1 + {2'd0, loop_j};
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_CS1_INTT;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_CS1_INTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_INV;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_Z_ADD;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_Z_ADD: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_ADD;
                    ntt_dst   <= SLOT_Z + {2'd0, loop_j};
                    ntt_sa    <= SLOT_Y + {2'd0, loop_j};
                    ntt_sb    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_Z_NORM;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_Z_NORM: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_NORM;
                    aux_sa    <= SLOT_Z + {2'd0, loop_j};
                    aux_bound <= BOUND_Z;
                    aux_clr   <= (loop_j == 4'd0);
                    aux_start <= 1'b1;
                    ret_state <= ST_SG_Z_CHK;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_SG_Z_CHK: begin
                    if (aux_nfail) begin
                        loop_j <= 4'd0;
                        state  <= ST_SG_LOOP_Y; // REJECT!
                    end else if (loop_j == 4'd6) begin
                        loop_i <= 4'd0;
                        state  <= ST_SG_CS2_MUL;
                    end else begin
                        loop_j <= loop_j + 4'd1;
                        state  <= ST_SG_CS1_MUL;
                    end
                end

                ST_SG_CS2_MUL: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_PWMUL;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_sa    <= SLOT_CHAT;
                    ntt_sb    <= SLOT_S2 + {2'd0, loop_i};
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_CS2_INTT;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_CS2_INTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_INV;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_WCS2_SUB;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_WCS2_SUB: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_SUB;
                    ntt_dst   <= SLOT_ACC; // w[i] - cs2[i]
                    ntt_sa    <= SLOT_W + {2'd0, loop_i};
                    ntt_sb    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_R0_NORM;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_R0_NORM: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_R0N;
                    aux_sa    <= SLOT_ACC;
                    aux_bound <= BOUND_R0;
                    aux_clr   <= (loop_i == 4'd0); // clears hint_count & norm_fail once at i==0
                    aux_start <= 1'b1;
                    ret_state <= ST_SG_R0_CHK;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_SG_R0_CHK: begin
                    if (aux_nfail) begin
                        loop_j <= 4'd0;
                        state  <= ST_SG_LOOP_Y; // REJECT!
                    end else begin
                        state  <= ST_SG_CT0_MUL;
                    end
                end

                ST_SG_CT0_MUL: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_PWMUL;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_sa    <= SLOT_CHAT;
                    ntt_sb    <= SLOT_T0 + {2'd0, loop_i};
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_CT0_INTT;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_CT0_INTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_INV;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_CT0_NORM;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_CT0_NORM: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_NORM;
                    aux_sa    <= SLOT_TMP1;
                    aux_bound <= BOUND_CT0;
                    aux_clr   <= 1'b0;
                    aux_start <= 1'b1;
                    ret_state <= ST_SG_CT0_CHK;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_SG_CT0_CHK: begin
                    if (aux_nfail) begin
                        loop_j <= 4'd0;
                        state  <= ST_SG_LOOP_Y; // REJECT!
                    end else begin
                        state  <= ST_SG_H_ADD;
                    end
                end

                ST_SG_H_ADD: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_ADD;
                    ntt_dst   <= SLOT_TMP2; // w - cs2 + ct0
                    ntt_sa    <= SLOT_ACC;
                    ntt_sb    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_H_NEG;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_H_NEG: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_NEG;
                    ntt_dst   <= SLOT_TMP1; // -ct0
                    ntt_sa    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_SG_H_MAKE;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_SG_H_MAKE: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_MH;
                    aux_sa    <= SLOT_TMP1; // z = -ct0
                    aux_sb    <= SLOT_TMP2; // r = w - cs2 + ct0
                    aux_da    <= SLOT_H + {2'd0, loop_i};
                    aux_clr   <= 1'b0;
                    aux_start <= 1'b1;
                    ret_state <= ST_SG_H_CHK;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_SG_H_CHK: begin
                    if (aux_hcnt > 11'd75) begin
                        loop_j <= 4'd0;
                        state  <= ST_SG_LOOP_Y; // REJECT!
                    end else if (loop_i == 4'd7) begin
                        loop_j <= 4'd0;
                        state  <= ST_SG_PACK_Z;
                    end else begin
                        loop_i <= loop_i + 4'd1;
                        state  <= ST_SG_CS2_MUL;
                    end
                end

                ST_SG_PACK_Z: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PZ;
                    cd_slot   <= SLOT_Z + {2'd0, loop_j};
                    cd_base   <= ADDR_SIG + 14'd64 + j_x_640;
                    cd_start  <= 1'b1;
                    if (loop_j == 4'd6) begin
                        ret_state <= ST_SG_PACK_H;
                    end else begin
                        loop_j    <= loop_j + 4'd1;
                        ret_state <= ST_SG_PACK_Z;
                    end
                    state <= ST_SUB_WAIT_CODEC;
                end

                ST_SG_PACK_H: begin
                    p_owner      <= OWN_CODEC;
                    b_owner      <= OWN_CODEC;
                    cd_mode      <= CD_PH;
                    cd_slot      <= SLOT_H;
                    cd_base      <= ADDR_SIG + 14'd4544; // 64 + 4480
                    cd_start     <= 1'b1;
                    out_seg      <= 2'd0;
                    ptr_a        <= ADDR_SIG;
                    len_left     <= 14'd4627;
                    out_sec_r    <= 1'b0;
                    out_buf_v    <= 1'b0;
                    out_prefetch <= 1'b0;
                    ret_state    <= ST_STREAM_OUT;
                    state        <= ST_SUB_WAIT_CODEC;
                end

                // =============================================================
                // VERIFY (FIPS 204 Algorithm 8 + Pure/Internal)
                // =============================================================
                ST_VR_UNP_H: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_UH;
                    cd_slot   <= SLOT_H;
                    cd_base   <= ADDR_SIG + 14'd4544;
                    cd_start  <= 1'b1;
                    ret_state <= ST_VR_CHK_H;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_VR_CHK_H: begin
                    if (cd_herr) begin
                        verify_ok <= 1'b0;
                        k_abort   <= 1'b1;
                        p_owner   <= OWN_ZERO;
                        b_owner   <= OWN_ZERO;
                        zero_cnt  <= 13'd0;
                        state     <= ST_ZEROIZE;
                    end else begin
                        loop_j <= 4'd0;
                        state  <= ST_VR_UNP_Z;
                    end
                end

                ST_VR_UNP_Z: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_UZ;
                    cd_slot   <= SLOT_Z + {2'd0, loop_j};
                    cd_base   <= ADDR_SIG + 14'd64 + j_x_640;
                    cd_start  <= 1'b1;
                    ret_state <= ST_VR_Z_NORM;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_VR_Z_NORM: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_NORM;
                    aux_sa    <= SLOT_Z + {2'd0, loop_j};
                    aux_bound <= BOUND_Z;
                    aux_clr   <= (loop_j == 4'd0);
                    aux_start <= 1'b1;
                    ret_state <= ST_VR_Z_CHK;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_VR_Z_CHK: begin
                    if (aux_nfail) begin
                        verify_ok <= 1'b0;
                        k_abort   <= 1'b1;
                        p_owner   <= OWN_ZERO;
                        b_owner   <= OWN_ZERO;
                        zero_cnt  <= 13'd0;
                        state     <= ST_ZEROIZE;
                    end else begin
                        state <= ST_VR_Z_NTT;
                    end
                end

                ST_VR_Z_NTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_Z + {2'd0, loop_j};
                    ntt_start <= 1'b1;
                    if (loop_j == 4'd6) begin
                        ret_state <= ST_VR_TR;
                    end else begin
                        loop_j    <= loop_j + 4'd1;
                        ret_state <= ST_VR_UNP_Z;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_VR_TR: if (k_sready) begin
                    // tr = SHAKE256(pk, 64) -> ADDR_TR_VER
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd2592;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_PK_VER;
                    h_left       <= 14'd2592;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b0;
                    h_is_ctilde  <= 1'b0;
                    h_seg        <= 3'd0;
                    h_sqz_dst    <= ADDR_TR_VER;
                    h_sqz_left   <= 14'd64;
                    ret_state    <= ST_VR_MU;
                    state        <= ST_SUB_HASH_ABS;
                end

                ST_VR_MU: if (k_sready) begin
                    k_mode       <= 2'd3;
                    k_mlen       <= mu_total_len;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_seg        <= 3'd0;
                    h_ptr        <= ADDR_TR_VER;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_sqz_dst    <= ADDR_MU;
                    h_sqz_left   <= 14'd64;
                    ret_state    <= ST_VR_BALL;
                    state        <= ST_SUB_MU_FEED;
                end

                ST_VR_BALL: if (k_sready) begin
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd64;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_SIG;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b0;
                    samp_mode    <= SAMP_BALL;
                    samp_dst     <= SLOT_CHAT;
                    ret_state    <= ST_VR_BALL_NTT;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_VR_BALL_NTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_CHAT;
                    ntt_start <= 1'b1;
                    loop_i    <= 4'd0;
                    loop_j    <= 4'd0;
                    ret_state <= ST_VR_AZ_A;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_VR_AZ_A: if (k_sready) begin
                    k_mode       <= 2'd2;
                    k_mlen       <= 32'd34;
                    k_xlen       <= 32'hFFFF_FFFF;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_PK_VER; // pk.rho
                    h_left       <= 14'd32;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b1;
                    h_suf0       <= {4'd0, loop_j};
                    h_suf1       <= {4'd0, loop_i};
                    h_suf_len    <= 2'd2;
                    h_suf_idx    <= 2'd0;
                    samp_mode    <= SAMP_NTT;
                    samp_dst     <= SLOT_AIJ;
                    ret_state    <= ST_VR_AZ_MAC;
                    state        <= ST_SUB_SAMP_FEED;
                end

                ST_VR_AZ_MAC: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= (loop_j == 4'd0) ? NTT_PWMUL : NTT_PWMAC;
                    ntt_dst   <= SLOT_ACC;
                    ntt_sa    <= SLOT_AIJ;
                    ntt_sb    <= SLOT_Z + {2'd0, loop_j};
                    ntt_start <= 1'b1;
                    if (loop_j == 4'd6) begin
                        ret_state <= ST_VR_UT1;
                    end else begin
                        loop_j    <= loop_j + 4'd1;
                        ret_state <= ST_VR_AZ_A;
                    end
                    state <= ST_SUB_WAIT_NTT;
                end

                ST_VR_UT1: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_UT1;
                    cd_slot   <= SLOT_TMP1;
                    cd_base   <= ADDR_PK_VER + 14'd32 + i_x_320;
                    cd_start  <= 1'b1;
                    ret_state <= ST_VR_SHD;
                    state     <= ST_SUB_WAIT_CODEC;
                end

                ST_VR_SHD: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_SHD;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_sa    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_VR_T1_NTT;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_VR_T1_NTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_FWD;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_VR_CT1_MUL;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_VR_CT1_MUL: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_PWMUL;
                    ntt_dst   <= SLOT_TMP1;
                    ntt_sa    <= SLOT_CHAT;
                    ntt_sb    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_VR_W_SUB;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_VR_W_SUB: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_SUB;
                    ntt_dst   <= SLOT_ACC;
                    ntt_sa    <= SLOT_ACC;
                    ntt_sb    <= SLOT_TMP1;
                    ntt_start <= 1'b1;
                    ret_state <= ST_VR_W_INTT;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_VR_W_INTT: begin
                    p_owner   <= OWN_NTT;
                    ntt_mode  <= NTT_INV;
                    ntt_dst   <= SLOT_ACC;
                    ntt_start <= 1'b1;
                    ret_state <= ST_VR_UH;
                    state     <= ST_SUB_WAIT_NTT;
                end

                ST_VR_UH: begin
                    p_owner   <= OWN_AUX;
                    aux_mode  <= AUX_UH;
                    aux_sa    <= SLOT_H + {2'd0, loop_i};
                    aux_sb    <= SLOT_ACC;
                    aux_da    <= SLOT_TMP1;
                    aux_clr   <= 1'b0;
                    aux_start <= 1'b1;
                    ret_state <= ST_VR_PW1;
                    state     <= ST_SUB_WAIT_AUX;
                end

                ST_VR_PW1: begin
                    p_owner   <= OWN_CODEC;
                    b_owner   <= OWN_CODEC;
                    cd_mode   <= CD_PW1;
                    cd_slot   <= SLOT_TMP1;
                    cd_base   <= ADDR_W1 + i_x_128;
                    cd_start  <= 1'b1;
                    if (loop_i == 4'd7) begin
                        ret_state <= ST_VR_CTILDE;
                    end else begin
                        loop_i    <= loop_i + 4'd1;
                        loop_j    <= 4'd0;
                        ret_state <= ST_VR_AZ_A;
                    end
                    state <= ST_SUB_WAIT_CODEC;
                end

                ST_VR_CTILDE: if (k_sready) begin
                    k_mode       <= 2'd3;
                    k_mlen       <= 32'd1088;
                    k_xlen       <= 32'd64;
                    k_start      <= 1'b1;
                    h_ptr        <= ADDR_MU;
                    h_left       <= 14'd64;
                    h_rd_pending <= 1'b0;
                    h_use_suffix <= 1'b0;
                    h_is_ctilde  <= 1'b1;
                    h_seg        <= 3'd0;
                    h_sqz_dst    <= ADDR_CTILDE_CHK;
                    h_sqz_left   <= 14'd64;
                    cmp_idx      <= 7'd0;
                    cmp_rd_v     <= 1'b0;
                    cmp_diff     <= 8'd0;
                    ret_state    <= ST_VR_CMP;
                    state        <= ST_SUB_HASH_ABS;
                end

                ST_VR_CMP: begin
                    cmp_rd_v <= 1'b0;
                    if (cmp_rd_v)
                        cmp_diff <= cmp_diff | (bm_dout_a ^ bm_dout_b);
                    if (cmp_idx < 7'd64) begin
                        cmp_rd_v <= 1'b1;
                        cmp_idx  <= cmp_idx + 7'd1;
                    end else if (!cmp_rd_v) begin
                        verify_ok <= (cmp_diff == 8'd0);
                        k_abort   <= 1'b1;
                        p_owner   <= OWN_ZERO;
                        b_owner   <= OWN_ZERO;
                        zero_cnt  <= 13'd0;
                        state     <= ST_ZEROIZE;
                    end
                end

                // =============================================================
                // STREAM OUT (1-byte prefetched AXI-style valid/ready)
                // =============================================================
                ST_STREAM_OUT: begin
                    if (out_prefetch) begin
                        out_buf_v    <= 1'b1;
                        out_buf_d    <= bm_dout_a;
                        out_prefetch <= 1'b0;
                    end else if (!out_buf_v) begin
                        if (len_left > 14'd0) begin
                            ptr_a        <= ptr_a + 14'd1;
                            len_left     <= len_left - 14'd1;
                            out_prefetch <= 1'b1;
                        end else if (op_r == OP_KEYGEN && out_seg == 2'd0) begin
                            // Switch from pk (public) to sk (secret)
                            out_seg   <= 2'd1;
                            ptr_a     <= ADDR_SK;
                            len_left  <= 14'd4896;
                            out_sec_r <= 1'b1;
                        end else begin
                            k_abort  <= 1'b1;
                            p_owner  <= OWN_ZERO;
                            b_owner  <= OWN_ZERO;
                            zero_cnt <= 13'd0;
                            state    <= ST_ZEROIZE;
                        end
                    end else if (out_ready) begin
                        if (len_left > 14'd0) begin
                            ptr_a        <= ptr_a + 14'd1;
                            len_left     <= len_left - 14'd1;
                            out_buf_v    <= 1'b0;
                            out_prefetch <= 1'b1;
                        end else begin
                            out_buf_v <= 1'b0;
                        end
                    end
                end

                // =============================================================
                // PARALLEL DUAL-PORT BRAM ZEROIZATION (8192 cycles)
                // =============================================================
                ST_ZEROIZE: begin
                    if (zero_cnt == 13'd8191) begin
                        p_owner  <= OWN_CORE;
                        b_owner  <= OWN_CORE;
                        zeroized <= 1'b1;
                        done     <= 1'b1;
                        state    <= ST_IDLE;
                    end else begin
                        zero_cnt <= zero_cnt + 13'd1;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
