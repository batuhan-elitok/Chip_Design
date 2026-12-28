`timescale 1ns/1ps
`default_nettype none
// Security wrapper around mlkem_unified_core (ML-KEM-1024):
// 1. Physically separates public outputs (ek, ct -> pub_out_*) from secret outputs (dk, ss -> sec_out_*).
// 2. Enforces LOAD frame watchdog timeout (auto-abort + wipe on truncated input streams).
// 3. Supports production RNG injection (TEST_DETERMINISTIC=0: d||z and m sourced from rng_data,
//    with rng_fault abort) vs KAT/ACVP mode (TEST_DETERMINISTIC=1: caller supplies all input bytes).
module mlkem_secure_wrapper #(
    parameter integer IMPL               = 1,
    parameter integer TEST_DETERMINISTIC = 0,
    parameter integer LOAD_TIMEOUT       = 16384
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,
    input  wire       abort,
    input  wire [1:0] operation,
    output wire       start_ready,
    output wire       busy,

    // External public/command input byte stream
    // TEST_DETERMINISTIC=1: op0=64B(d||z), op1=1600B(ek||m), op2=4736B(dk||ct)
    // TEST_DETERMINISTIC=0: op0=0B (d||z from RNG), op1=1568B(ek, m from RNG), op2=4736B(dk||ct)
    input  wire       in_valid,
    input  wire [7:0] in_data,
    input  wire       in_last,
    output wire       in_ready,

    // Internal approved entropy / DRBG interface (used when TEST_DETERMINISTIC==0)
    input  wire       rng_valid,
    input  wire [7:0] rng_data,
    input  wire       rng_fault,
    output wire       rng_ready,

    // Separated public output stream: ek (op0: 1568B) or ct (op1: 1568B)
    output wire       pub_out_valid,
    output wire [7:0] pub_out_data,
    output wire       pub_out_last,
    input  wire       pub_out_ready,

    // Separated secret output stream: dk (op0: 3168B) or ss (op1/op2: 32B)
    output wire       sec_out_valid,
    output wire [7:0] sec_out_data,
    output wire       sec_out_last,
    input  wire       sec_out_ready,

    output wire       done,
    output wire       error,
    output reg        timeout_fault,
    output reg        entropy_fault
);
    reg  [1:0]  latched_op;
    reg         active;
    reg  [12:0] in_cnt;
    reg  [12:0] out_cnt;
    reg  [31:0] wd_cnt;
    reg         wd_abort;
    reg         rng_abort;

    wire        core_sr, core_busy, core_ir, core_ov, core_ol, core_done, core_err;
    wire [7:0]  core_od;

    // Input muxing: in production mode (TEST_DETERMINISTIC==0),
    //   op0: all 64B (0..63) come from RNG;
    //   op1: 0..1567 (ek) from external in_data, 1568..1599 (m) from RNG;
    //   op2: all 4736B (dk||ct) from external in_data.
    wire use_rng = (TEST_DETERMINISTIC == 0) && active && (
        (latched_op == 2'd0) ||
        (latched_op == 2'd1 && in_cnt >= 13'd1568)
    );

    wire [12:0] core_in_final = (latched_op == 2'd0) ? 13'd63 :
                                (latched_op == 2'd1) ? 13'd1599 : 13'd4735;
    wire [12:0] ext_in_final  = (TEST_DETERMINISTIC != 0) ? core_in_final :
                                (latched_op == 2'd1) ? 13'd1567 : 13'd4735;

    wire core_iv    = use_rng ? (rng_valid && !rng_fault) : in_valid;
    wire [7:0] core_id = use_rng ? rng_data : in_data;
    // In production Encaps (op=1), external ek ends at byte 1567; mismatch forces core frame error.
    wire core_il    = use_rng ? (in_cnt == core_in_final) :
                      ((TEST_DETERMINISTIC == 0 && latched_op == 2'd1) ? (in_last != (in_cnt == ext_in_final)) : in_last);

    assign in_ready  = !use_rng && core_ir && !wd_abort && !rng_abort;
    assign rng_ready =  use_rng && core_ir && !wd_abort && !rng_abort && !rng_fault;

    // Output channel demultiplexer:
    //   op0 (KeyGen): 0..1567 -> pub (ek), 1568..4735 -> sec (dk)
    //   op1 (Encaps): 0..31   -> sec (ss), 32..1599   -> pub (ct)
    //   op2 (Decaps): 0..31   -> sec (ss)
    wire out_is_pub = (latched_op == 2'd0 && out_cnt < 13'd1568) ||
                      (latched_op == 2'd1 && out_cnt >= 13'd32);
    wire out_is_sec = !out_is_pub;

    assign pub_out_valid = core_ov && out_is_pub;
    assign pub_out_data  = pub_out_valid ? core_od : 8'd0;
    assign pub_out_last  = pub_out_valid && (
        (latched_op == 2'd0 && out_cnt == 13'd1567) ||
        (latched_op == 2'd1 && out_cnt == 13'd1599)
    );

    assign sec_out_valid = core_ov && out_is_sec;
    assign sec_out_data  = sec_out_valid ? core_od : 8'd0;
    assign sec_out_last  = sec_out_valid && (
        (latched_op == 2'd0 && out_cnt == 13'd4735) ||
        (latched_op == 2'd1 && out_cnt == 13'd31)   ||
        (latched_op == 2'd2 && out_cnt == 13'd31)
    );

    wire core_or = out_is_pub ? pub_out_ready : sec_out_ready;
    wire core_abort = abort || wd_abort || rng_abort;

    mlkem_unified_core #(.IMPL(IMPL)) core(
        .clk(clk), .rst_n(rst_n), .start(start), .abort(core_abort),
        .operation(operation), .start_ready(core_sr), .busy(core_busy),
        .in_valid(core_iv), .in_data(core_id), .in_last(core_il), .in_ready(core_ir),
        .out_valid(core_ov), .out_data(core_od), .out_last(core_ol), .out_ready(core_or),
        .done(core_done), .error(core_err)
    );

    assign start_ready = core_sr;
    assign busy        = core_busy;
    assign done        = core_done;
    assign error       = core_err;

    always @(posedge clk) begin
        if (!rst_n) begin
            latched_op <= 2'd0; active <= 1'b0; in_cnt <= 13'd0; out_cnt <= 13'd0;
            wd_cnt <= 32'd0; wd_abort <= 1'b0; rng_abort <= 1'b0;
            timeout_fault <= 1'b0; entropy_fault <= 1'b0;
        end else begin
            wd_abort  <= 1'b0;
            rng_abort <= 1'b0;
            if (start && core_sr) begin
                latched_op <= operation;
                active     <= (operation != 2'd3);
                in_cnt     <= 13'd0;
                out_cnt    <= 13'd0;
                wd_cnt     <= 32'd0;
                timeout_fault <= 1'b0;
                entropy_fault <= 1'b0;
            end else if (core_done) begin
                active <= 1'b0; in_cnt <= 13'd0; out_cnt <= 13'd0; wd_cnt <= 32'd0;
            end else if (active) begin
                if (use_rng && rng_fault) begin
                    rng_abort     <= 1'b1;
                    entropy_fault <= 1'b1;
                end
                if (core_ir && core_iv && !core_abort) begin
                    in_cnt <= in_cnt + 13'd1;
                    wd_cnt <= 32'd0;
                end else if (core_ir && !core_iv && !core_abort) begin
                    if (LOAD_TIMEOUT > 0 && wd_cnt + 32'd1 >= LOAD_TIMEOUT) begin
                        wd_abort      <= 1'b1;
                        timeout_fault <= 1'b1;
                    end else begin
                        wd_cnt <= wd_cnt + 32'd1;
                    end
                end else begin
                    wd_cnt <= 32'd0;
                end
                if (core_ov && core_or && !core_abort) begin
                    out_cnt <= out_cnt + 13'd1;
                end
            end
        end
    end

`ifdef FORMAL
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);

        // P1: Strict physical mutual exclusion between public (ek/ct) and secret (dk/ss) outputs
        assert(!(pub_out_valid && sec_out_valid));

        // P2: Zero-value gating when output streams are inactive
        if (!pub_out_valid) assert(pub_out_data == 8'd0);
        if (!sec_out_valid) assert(sec_out_data == 8'd0);

        // P3: Entropy fault immediately blocks rng_ready and prevents RNG ingestion
        if (rng_fault) begin
            assert(!rng_ready);
            if (use_rng)
                assert(!core_iv);
        end

        // P4: Input channel mutual exclusion between external stream and TRNG port
        assert(!(in_ready && rng_ready));
    end

    always @(posedge clk) begin
        // P5: Production RNG fault during active RNG phase latches entropy_fault & triggers abort
        if (f_past_valid && $past(rst_n) && rst_n &&
            !($past(start) && $past(core_sr)) && !$past(core_done) &&
            $past(active) && $past(use_rng) && $past(rng_fault)) begin
            assert(entropy_fault);
            assert(rng_abort);
            assert(core_abort);
        end
    end
`endif
endmodule
`default_nettype wire
