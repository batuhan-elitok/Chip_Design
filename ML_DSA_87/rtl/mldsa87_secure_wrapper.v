`timescale 1ns/1ps
`default_nettype none
// Production Security Wrapper for NIST FIPS 204 ML-DSA-87 Hardware Core.
//
// Security Properties:
//   1. Public / Secret Output Channel Isolation:
//        - Public data (pk, sig) exits strictly on pub_out_*.
//        - Secret key (sk) exits strictly on sec_out_*.
//   2. Entropy Enforcement (TEST_DETERMINISTIC = 0 default):
//        - KeyGen 32B seed xi and Hedged Sign 32B rnd are sourced exclusively from external
//          TRNG/DRBG (rng_valid / rng_data / rng_ready).
//        - Deterministic Sign (sign_deterministic = 1) automatically injects 32 zero bytes as rnd.
//        - When TEST_DETERMINISTIC = 1 (KAT / OpenSSL fixed-seed validation), host supplies xi/rnd.
//   3. Fault & Zeroization Handling:
//        - Any rng_fault or zeroize_req immediately latches fault_latched (for rng_fault) and
//          asserts synchronous abort -> full parallel 8192-cycle dual-port BRAM + Keccak wipe.
module mldsa87_secure_wrapper #(
    parameter integer TEST_DETERMINISTIC = 0
)(
    input  wire        clk,
    input  wire        rst_n,

    // Operation control
    input  wire        start,
    input  wire [1:0]  op,                 // 0:KEYGEN, 1:SIGN, 2:VERIFY, 3:ZEROIZE
    input  wire        pure_mode,          // 1:Pure ML-DSA, 0:Internal FIPS 204
    input  wire        sign_deterministic, // 1:rnd=0x00*32, 0:hedged from RNG
    input  wire [7:0]  ctx_len,
    input  wire [12:0] msg_len,
    input  wire        zeroize_req,

    // Status
    output wire        busy,
    output wire        done,
    output wire        verify_ok,
    output wire        zeroized,
    output reg         fault_latched,

    // External TRNG / DRBG interface
    input  wire        rng_valid,
    input  wire [7:0]  rng_data,
    output wire        rng_ready,
    input  wire        rng_fault,

    // Host input stream (KeyGen: unused if TEST_DETERMINISTIC=0; Sign: sk||ctx||msg; Verify: pk||sig||ctx||msg)
    input  wire        in_valid,
    input  wire [7:0]  in_data,
    output wire        in_ready,

    // Public output stream (pk, sig)
    output wire        pub_out_valid,
    output wire [7:0]  pub_out_data,
    input  wire        pub_out_ready,

    // Isolated secret output stream (sk only)
    output wire        sec_out_valid,
    output wire [7:0]  sec_out_data,
    input  wire        sec_out_ready
);
    localparam [1:0] OP_KEYGEN  = 2'd0;
    localparam [1:0] OP_SIGN    = 2'd1;
    localparam [1:0] OP_ZEROIZE = 2'd3;

    localparam [1:0] SRC_HOST = 2'd0;
    localparam [1:0] SRC_RNG  = 2'd1;
    localparam [1:0] SRC_ZERO = 2'd2;

    reg [1:0] seed_src;
    reg [5:0] seed_left; // 0..32 bytes of xi or rnd injected before host stream

    wire core_busy, core_done, core_vok, core_zeroized;
    wire core_in_ready;
    wire core_out_valid, core_out_secret;
    wire [7:0] core_out_data;

    wire need_rng_now  = core_busy && (seed_left != 6'd0) && (seed_src == SRC_RNG);
    wire need_zero_now = core_busy && (seed_left != 6'd0) && (seed_src == SRC_ZERO);
    wire host_turn     = core_busy && (seed_left == 6'd0 || seed_src == SRC_HOST);

    wire fault_trigger = rng_fault && (need_rng_now || (start && (op == OP_KEYGEN || (op == OP_SIGN && !sign_deterministic)) && (TEST_DETERMINISTIC == 0)));
    wire core_abort    = zeroize_req || fault_trigger || (core_busy && fault_latched && !core_zeroized);

    wire core_start    = start && !zeroize_req && !fault_trigger && (!fault_latched || (op == OP_ZEROIZE));

    wire core_in_valid = need_rng_now  ? (rng_valid && !rng_fault) :
                         need_zero_now ? 1'b1 :
                                         in_valid;
    wire [7:0] core_in_data = need_rng_now  ? rng_data :
                              need_zero_now ? 8'd0     :
                                              in_data;

    assign rng_ready = need_rng_now && core_in_ready && !rng_fault;
    assign in_ready  = host_turn && core_in_ready;

    // Strict public vs secret output channel demultiplexer
    assign pub_out_valid = core_out_valid && !core_out_secret;
    assign pub_out_data  = pub_out_valid ? core_out_data : 8'd0;

    assign sec_out_valid = core_out_valid && core_out_secret;
    assign sec_out_data  = sec_out_valid ? core_out_data : 8'd0;

    wire core_out_ready = core_out_secret ? sec_out_ready : pub_out_ready;

    assign busy      = core_busy;
    assign done      = core_done;
    assign verify_ok = core_vok && !fault_latched;
    assign zeroized  = core_zeroized;

    mldsa87_unified_core u_core (
        .clk           (clk),
        .rst_n         (rst_n),
        .start         (core_start),
        .op            (op),
        .pure_mode     (pure_mode),
        .ctx_len       (ctx_len),
        .msg_len       (msg_len),
        .abort         (core_abort),
        .busy          (core_busy),
        .done          (core_done),
        .verify_ok     (core_vok),
        .zeroized      (core_zeroized),
        .in_valid      (core_in_valid),
        .in_data       (core_in_data),
        .in_ready      (core_in_ready),
        .out_valid     (core_out_valid),
        .out_data      (core_out_data),
        .out_is_secret (core_out_secret),
        .out_ready     (core_out_ready)
    );

    always @(posedge clk) begin
        if (!rst_n) begin
            seed_src      <= SRC_HOST;
            seed_left     <= 6'd0;
            fault_latched <= 1'b0;
        end else begin
            if (zeroize_req || (start && op == OP_ZEROIZE)) begin
                fault_latched <= 1'b0;
                seed_left     <= 6'd0;
            end else if (fault_trigger) begin
                fault_latched <= 1'b1;
                seed_left     <= 6'd0;
            end

            if (core_start) begin
                if (op == OP_KEYGEN) begin
                    seed_left <= 6'd32;
                    seed_src  <= (TEST_DETERMINISTIC != 0) ? SRC_HOST : SRC_RNG;
                end else if (op == OP_SIGN) begin
                    seed_left <= 6'd32;
                    if (sign_deterministic)
                        seed_src <= SRC_ZERO;
                    else
                        seed_src <= (TEST_DETERMINISTIC != 0) ? SRC_HOST : SRC_RNG;
                end else begin
                    seed_left <= 6'd0;
                    seed_src  <= SRC_HOST;
                end
            end else if (core_busy && seed_left != 6'd0 && core_in_valid && core_in_ready) begin
                seed_left <= seed_left - 6'd1;
            end else if (core_done) begin
                seed_left <= 6'd0;
            end
        end
    end

`ifdef FORMAL
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);

        // P1: Strict physical mutual exclusion between public (pk/sig) and secret (sk) channels
        assert(!(pub_out_valid && sec_out_valid));

        // P2: Zero-value gating when inactive
        if (!pub_out_valid) assert(pub_out_data == 8'd0);
        if (!sec_out_valid) assert(sec_out_data == 8'd0);

        // P3: Fault lockout — faulted wrapper NEVER reports verify_ok and blocks non-ZEROIZE ops
        if (fault_latched) begin
            assert(!verify_ok);
            if (op != OP_ZEROIZE)
                assert(!core_start);
        end

        // P4: RNG fault immediately blocks rng_ready and triggers synchronous abort when RNG needed
        if (rng_fault) begin
            assert(!rng_ready);
            if (need_rng_now) begin
                assert(fault_trigger);
                assert(core_abort);
                assert(!core_in_valid);
            end
        end

        // P5: Host stream and RNG stream are mutually exclusive
        assert(!(in_ready && rng_ready));
    end

    always @(posedge clk) begin
        if (f_past_valid && $past(rst_n) && rst_n) begin
            // P6: Fault latch can ONLY clear via explicit zeroize_req or OP_ZEROIZE start
            if ($past(fault_latched) && !fault_latched) begin
                assert($past(zeroize_req) || ($past(start) && ($past(op) == OP_ZEROIZE)));
            end

            // P7: Active RNG fault latches fault_latched on next cycle (unless zeroize clears)
            if ($past(fault_trigger) &&
                !$past(zeroize_req) && !($past(start) && ($past(op) == OP_ZEROIZE))) begin
                assert(fault_latched);
            end
        end
    end
`endif
endmodule
`default_nettype wire
