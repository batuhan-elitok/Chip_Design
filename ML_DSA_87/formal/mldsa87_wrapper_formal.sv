`timescale 1ns/1ps
`default_nettype none
// SymbiYosys Formal Security Verification Harness for ML-DSA-87 (NIST FIPS 204):
// Proves channel isolation, zero-value gating, fault lockout + zeroize-only recovery,
// RNG fault immediate abort, AXI4-Lite protocol compliance & secret non-interference (mode prove).
module mldsa87_wrapper_formal (
    input  wire        aclk,
    input  wire        aresetn,

    input  wire [5:0]  s_axil_awaddr,
    input  wire        s_axil_awvalid,
    input  wire [31:0] s_axil_wdata,
    input  wire [3:0]  s_axil_wstrb,
    input  wire        s_axil_wvalid,
    input  wire        s_axil_bready,
    input  wire [5:0]  s_axil_araddr,
    input  wire        s_axil_arvalid,
    input  wire        s_axil_rready,

    input  wire        rng_valid,
    input  wire [7:0]  rng_data,
    input  wire        rng_fault,

    input  wire        s_axis_in_tvalid,
    input  wire [7:0]  s_axis_in_tdata,
    input  wire        m_axis_pub_tready,
    input  wire        m_axis_sec_tready
);
    wire        awready, wready, bvalid, arready, rvalid, irq;
    wire [1:0]  bresp, rresp;
    wire [31:0] rdata;
    wire        rng_ready, in_tready;
    wire        pub_tvalid, sec_tvalid;
    wire [7:0]  pub_tdata, sec_tdata;

    mldsa87_axi_wrapper #(
        .TEST_DETERMINISTIC(0)
    ) dut (
        .aclk              (aclk),
        .aresetn           (aresetn),
        .s_axil_awaddr     (s_axil_awaddr),
        .s_axil_awvalid    (s_axil_awvalid),
        .s_axil_awready    (awready),
        .s_axil_wdata      (s_axil_wdata),
        .s_axil_wstrb      (s_axil_wstrb),
        .s_axil_wvalid     (s_axil_wvalid),
        .s_axil_wready     (wready),
        .s_axil_bresp      (bresp),
        .s_axil_bvalid     (bvalid),
        .s_axil_bready     (s_axil_bready),
        .s_axil_araddr     (s_axil_araddr),
        .s_axil_arvalid    (s_axil_arvalid),
        .s_axil_arready    (arready),
        .s_axil_rdata      (rdata),
        .s_axil_rresp      (rresp),
        .s_axil_rvalid     (rvalid),
        .s_axil_rready     (s_axil_rready),
        .irq               (irq),
        .rng_valid         (rng_valid),
        .rng_data          (rng_data),
        .rng_ready         (rng_ready),
        .rng_fault         (rng_fault),
        .s_axis_in_tvalid  (s_axis_in_tvalid),
        .s_axis_in_tdata   (s_axis_in_tdata),
        .s_axis_in_tready  (in_tready),
        .m_axis_pub_tvalid (pub_tvalid),
        .m_axis_pub_tdata  (pub_tdata),
        .m_axis_pub_tready (m_axis_pub_tready),
        .m_axis_sec_tvalid (sec_tvalid),
        .m_axis_sec_tdata  (sec_tdata),
        .m_axis_sec_tready (m_axis_sec_tready)
    );

    reg f_past_valid = 1'b0;
    always @(posedge aclk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!aresetn);
    end

    // ---- Combinational Security Invariants (All Cycles) ----
    always @(*) begin
        // P1: Strict physical mutual exclusion between public (pk/sig) and secret (sk) channels
        assert(!(pub_tvalid && sec_tvalid));

        // P2: Zero-value gating when inactive
        if (!pub_tvalid) assert(pub_tdata == 8'd0);
        if (!sec_tvalid) assert(sec_tdata == 8'd0);

        // P3: Fault lockout — faulted wrapper NEVER reports verify_ok and blocks non-ZEROIZE ops
        if (dut.u_mldsa.fault_latched) begin
            assert(!dut.u_mldsa.verify_ok);
            assert(irq);
            if (dut.op_reg != 2'd3)
                assert(!dut.u_mldsa.core_start);
        end

        // P4: RNG fault immediately blocks rng_ready and triggers synchronous abort when RNG needed
        if (rng_fault) begin
            assert(!rng_ready);
            if (dut.u_mldsa.need_rng_now) begin
                assert(dut.u_mldsa.fault_trigger);
                assert(dut.u_mldsa.core_abort);
                assert(!dut.u_mldsa.core_in_valid);
            end
        end

        // P5: Host stream and RNG stream are mutually exclusive
        assert(!(in_tready && rng_ready));

        // P6: AXI4-Lite responses always OKAY
        assert(bresp == 2'b00);
        assert(rresp == 2'b00);
    end

    // ---- Sequential & Inductive Invariants ----
    always @(posedge aclk) begin
        if (f_past_valid) begin
            // Inductive helper invariants on AXI4-Lite FSM state encoding
            assert(!(dut.aw_seen && awready));
            assert(!(dut.w_seen  && wready));
            assert(!(bvalid && (awready || wready)));
            assert(!(bvalid && (dut.aw_seen || dut.w_seen)));
            assert(!(rvalid && arready));
        end

        if (f_past_valid && $past(aresetn) && aresetn) begin
            // P7: AXI4-Lite BVALID/RVALID stability under backpressure
            if ($past(bvalid) && !$past(s_axil_bready))
                assert(bvalid);
            if ($past(rvalid) && !$past(s_axil_rready)) begin
                assert(rvalid);
                assert(rdata == $past(rdata));
            end

            // P8: Fault latch can ONLY clear via explicit zeroize_req or OP_ZEROIZE start
            if ($past(dut.u_mldsa.fault_latched) && !dut.u_mldsa.fault_latched) begin
                assert($past(dut.zeroize_pulse) || ($past(dut.start_pulse) && ($past(dut.op_reg) == 2'd3)));
            end

            // P9: Active RNG fault latches fault_latched on the very next cycle (unless zeroize clears)
            if ($past(dut.u_mldsa.fault_trigger) &&
                !$past(dut.zeroize_pulse) && !($past(dut.start_pulse) && ($past(dut.op_reg) == 2'd3))) begin
                assert(dut.u_mldsa.fault_latched);
            end

            // P10: AXI4-Lite Secret Non-Interference — rdata ONLY exposes legal CSR words
            if ($past(s_axil_arvalid && arready)) begin
                assert(rvalid);
                case ($past(s_axil_araddr[5:2]))
                    4'h0: assert(rdata[31:6] == 26'd0 && rdata[1:0] == 2'b00); // CTRL
                    4'h1: assert(rdata[31:7] == 25'd0 && rdata[6] == 1'b0);    // STATUS (TEST_DET=0)
                    4'h2: assert(rdata[31:21] == 11'd0);                       // LENGTHS
                    4'h4: assert(rdata == 32'h0204_0087);                      // VERSION
                    default: assert(rdata == 32'd0);
                endcase
            end
        end
    end
endmodule
`default_nettype wire
