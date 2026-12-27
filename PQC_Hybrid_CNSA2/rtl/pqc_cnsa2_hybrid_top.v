`timescale 1ns/1ps
`default_nettype none
// Post-Quantum Hybrid CNSA 2.0 Hardware Top Module (ML-KEM-1024 + AES-256-GCM).
// Integrates:
//   1. PolyCrypto/rtl/mlkem_secure_wrapper.v (NIST FIPS 203 ML-KEM-1024, untouched)
//   2. AES-256-GCM/rtl/aes256_gcm_top.v      (NIST FIPS 197 + SP 800-38D AEAD)
//
// Security isolation:
//   - KeyGen (op=0): ek -> pub_out_*, dk (3168B) -> dk_out_*; AES key loader disabled.
//   - Encaps (op=1): ct -> pub_out_*, ss (32B) -> strictly internal sec_key_* -> AES-256-GCM
//                    (dk_out_valid = 0, dk_out_data = 0; ss NEVER exits to external pins).
//   - Decaps (op=2): pub_out_valid = 0, dk_out_valid = 0; ss (32B) -> strictly internal AES-256-GCM.
//   - sys_zeroize wipes all AES-256-GCM key/GHASH/AES state and aborts/scrubs active KEM state.
module pqc_cnsa2_hybrid_top #(
    parameter integer IMPL               = 1,
    parameter integer TEST_DETERMINISTIC = 0,
    parameter integer LOAD_TIMEOUT       = 16384
)(
    input  wire         clk,
    input  wire         rst_n,
    input  wire         sys_zeroize,

    // ML-KEM-1024 Control & Public/Command Stream
    input  wire         kem_start,
    input  wire         kem_abort,
    input  wire [1:0]   kem_operation,      // 0=KeyGen, 1=Encaps, 2=Decaps
    output wire         kem_start_ready,
    output wire         kem_busy,
    output wire         kem_done,
    output wire         kem_error,
    output wire         kem_timeout_fault,
    output wire         kem_entropy_fault,

    input  wire         kem_in_valid,
    input  wire [7:0]   kem_in_data,
    input  wire         kem_in_last,
    output wire         kem_in_ready,

    // Approved Entropy / DRBG Port (used when TEST_DETERMINISTIC==0)
    input  wire         rng_valid,
    input  wire [7:0]   rng_data,
    input  wire         rng_fault,
    output wire         rng_ready,

    // Separated Public Output Stream (ek on KeyGen, ct on Encaps)
    output wire         pub_out_valid,
    output wire [7:0]   pub_out_data,
    output wire         pub_out_last,
    input  wire         pub_out_ready,

    // Separated KeyGen Decapsulation Key Output (dk ONLY on op=0; gated 0 during Encaps/Decaps)
    output wire         dk_out_valid,
    output wire [7:0]   dk_out_data,
    output wire         dk_out_last,
    input  wire         dk_out_ready,

    // AES-256-GCM Session Control (keyed strictly by internal ML-KEM shared secret ss)
    input  wire         gcm_start,
    input  wire         gcm_mode_dec,
    input  wire         gcm_has_aad,
    input  wire         gcm_has_data,
    input  wire [95:0]  gcm_iv,
    input  wire [127:0] gcm_exp_tag,
    output wire         gcm_ready,
    output wire         gcm_busy,
    output wire         gcm_done,
    output wire         gcm_key_loaded,
    output wire         gcm_key_err,

    // AES-256-GCM 128-bit AXI-Stream Input (tuser=1 AAD, tuser=0 Payload)
    input  wire [127:0] s_axis_tdata,
    input  wire [15:0]  s_axis_tkeep,
    input  wire         s_axis_tlast,
    input  wire         s_axis_tuser,
    input  wire         s_axis_tvalid,
    output wire         s_axis_tready,

    // AES-256-GCM 128-bit AXI-Stream Output
    output wire [127:0] m_axis_tdata,
    output wire [15:0]  m_axis_tkeep,
    output wire         m_axis_tlast,
    output wire         m_axis_tvalid,
    input  wire         m_axis_tready,

    // AES-256-GCM Tag & Constant-Time Auth Verification
    output wire [127:0] gcm_tag_out,
    output wire         gcm_tag_valid,
    output wire         gcm_auth_ok,
    output wire         gcm_auth_fail
);
    reg [1:0] latched_kem_op;
    reg       kem_active;

    wire       kem_sec_valid;
    wire [7:0] kem_sec_data;
    wire       kem_sec_last;
    wire       kem_sec_ready;
    wire       gcm_sec_ready;

    // Track active KEM operation to physically separate dk (op=0) from ss (op=1,2)
    always @(posedge clk) begin
        if (!rst_n) begin
            latched_kem_op <= 2'd0;
            kem_active     <= 1'b0;
        end else begin
            if (kem_start && kem_start_ready) begin
                latched_kem_op <= kem_operation;
                kem_active     <= (kem_operation != 2'd3);
            end else if (kem_done) begin
                kem_active <= 1'b0;
            end
        end
    end

    wire route_dk_to_ext = kem_active && (latched_kem_op == 2'd0);
    wire route_ss_to_gcm = kem_active && ((latched_kem_op == 2'd1) || (latched_kem_op == 2'd2));

    // External dk port is strictly zeroed during Encaps/Decaps
    assign dk_out_valid  = route_dk_to_ext ? kem_sec_valid : 1'b0;
    assign dk_out_data   = route_dk_to_ext ? kem_sec_data  : 8'd0;
    assign dk_out_last   = route_dk_to_ext ? kem_sec_last  : 1'b0;

    // Internal secret key bus (never exposed on module ports)
    wire       gcm_sec_valid = route_ss_to_gcm ? kem_sec_valid : 1'b0;
    wire [7:0] gcm_sec_data  = route_ss_to_gcm ? kem_sec_data  : 8'd0;
    wire       gcm_sec_last  = route_ss_to_gcm ? kem_sec_last  : 1'b0;

    assign kem_sec_ready = route_ss_to_gcm ? gcm_sec_ready :
                           route_dk_to_ext ? dk_out_ready  : 1'b0;

    wire kem_abort_int = kem_abort || (sys_zeroize && kem_busy);
    wire gcm_sec_abort = sys_zeroize || (kem_active && (kem_abort || kem_error));

    mlkem_secure_wrapper #(
        .IMPL              (IMPL),
        .TEST_DETERMINISTIC(TEST_DETERMINISTIC),
        .LOAD_TIMEOUT      (LOAD_TIMEOUT)
    ) u_mlkem (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (kem_start),
        .abort        (kem_abort_int),
        .operation    (kem_operation),
        .start_ready  (kem_start_ready),
        .busy         (kem_busy),
        .in_valid     (kem_in_valid),
        .in_data      (kem_in_data),
        .in_last      (kem_in_last),
        .in_ready     (kem_in_ready),
        .rng_valid    (rng_valid),
        .rng_data     (rng_data),
        .rng_fault    (rng_fault),
        .rng_ready    (rng_ready),
        .pub_out_valid(pub_out_valid),
        .pub_out_data (pub_out_data),
        .pub_out_last (pub_out_last),
        .pub_out_ready(pub_out_ready),
        .sec_out_valid(kem_sec_valid),
        .sec_out_data (kem_sec_data),
        .sec_out_last (kem_sec_last),
        .sec_out_ready(kem_sec_ready),
        .done         (kem_done),
        .error        (kem_error),
        .timeout_fault(kem_timeout_fault),
        .entropy_fault(kem_entropy_fault)
    );

    aes256_gcm_top u_aes_gcm (
        .clk           (clk),
        .rst_n         (rst_n),
        .zeroize       (sys_zeroize),
        .use_sec_key   (1'b1),
        .ext_key       (256'd0),
        .sec_key_accept(route_ss_to_gcm),
        .sec_key_abort (gcm_sec_abort),
        .sec_key_valid (gcm_sec_valid),
        .sec_key_data  (gcm_sec_data),
        .sec_key_last  (gcm_sec_last),
        .sec_key_ready (gcm_sec_ready),
        .key_loaded    (gcm_key_loaded),
        .key_err       (gcm_key_err),
        .start         (gcm_start),
        .mode_dec      (gcm_mode_dec),
        .has_aad       (gcm_has_aad),
        .has_data      (gcm_has_data),
        .iv            (gcm_iv),
        .exp_tag       (gcm_exp_tag),
        .ready         (gcm_ready),
        .busy          (gcm_busy),
        .done          (gcm_done),
        .s_axis_tdata  (s_axis_tdata),
        .s_axis_tkeep  (s_axis_tkeep),
        .s_axis_tlast  (s_axis_tlast),
        .s_axis_tuser  (s_axis_tuser),
        .s_axis_tvalid (s_axis_tvalid),
        .s_axis_tready (s_axis_tready),
        .m_axis_tdata  (m_axis_tdata),
        .m_axis_tkeep  (m_axis_tkeep),
        .m_axis_tlast  (m_axis_tlast),
        .m_axis_tvalid (m_axis_tvalid),
        .m_axis_tready (m_axis_tready),
        .tag_out       (gcm_tag_out),
        .tag_valid     (gcm_tag_valid),
        .auth_ok       (gcm_auth_ok),
        .auth_fail     (gcm_auth_fail)
    );
endmodule
`default_nettype wire
