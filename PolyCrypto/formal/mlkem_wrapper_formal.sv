`timescale 1ns/1ps
`default_nettype none
// SymbiYosys Formal Security Verification Harness for PolyCrypto (ML-KEM-1024):
// Proves channel isolation, zero-value gating, entropy-fault blocking, AXI4-Lite protocol
// compliance, and AXI4-Lite secret-data non-interference via full k-induction (mode prove).
module mlkem_wrapper_formal (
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
    input  wire        s_axis_in_tlast,
    input  wire        m_axis_pub_tready,
    input  wire        m_axis_sec_tready
);
    wire        awready, wready, bvalid, arready, rvalid, irq;
    wire [1:0]  bresp, rresp;
    wire [31:0] rdata;
    wire        rng_ready, in_tready;
    wire        pub_tvalid, pub_tlast, sec_tvalid, sec_tlast;
    wire [7:0]  pub_tdata, sec_tdata;

    mlkem_axi_wrapper #(
        .IMPL              (1),
        .TEST_DETERMINISTIC(0),
        .LOAD_TIMEOUT      (16)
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
        .rng_fault         (rng_fault),
        .rng_ready         (rng_ready),
        .s_axis_in_tvalid  (s_axis_in_tvalid),
        .s_axis_in_tdata   (s_axis_in_tdata),
        .s_axis_in_tlast   (s_axis_in_tlast),
        .s_axis_in_tready  (in_tready),
        .m_axis_pub_tvalid (pub_tvalid),
        .m_axis_pub_tdata  (pub_tdata),
        .m_axis_pub_tlast  (pub_tlast),
        .m_axis_pub_tready (m_axis_pub_tready),
        .m_axis_sec_tvalid (sec_tvalid),
        .m_axis_sec_tdata  (sec_tdata),
        .m_axis_sec_tlast  (sec_tlast),
        .m_axis_sec_tready (m_axis_sec_tready)
    );

    reg f_past_valid = 1'b0;
    always @(posedge aclk) f_past_valid <= 1'b1;

    // Initial reset assumption for BMC
    always @(*) begin
        if (!f_past_valid)
            assume(!aresetn);
    end

    // ---- Combinational Security Invariants (All Cycles) ----
    always @(*) begin
        // P1: Strict physical mutual exclusion between public (ek/ct) and secret (dk/ss) outputs
        assert(!(pub_tvalid && sec_tvalid));

        // P2: Zero-value gating when output streams are inactive
        if (!pub_tvalid) assert(pub_tdata == 8'd0);
        if (!sec_tvalid) assert(sec_tdata == 8'd0);

        // P3: Entropy fault immediately blocks rng_ready and prevents RNG data ingestion
        if (rng_fault) begin
            assert(!rng_ready);
            if (dut.u_mlkem.use_rng)
                assert(!dut.u_mlkem.core_iv);
        end

        // P4: Input channel mutual exclusion between external stream and TRNG port
        assert(!(in_tready && rng_ready));

        // P5: AXI4-Lite responses always OKAY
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
            // P6: AXI4-Lite BVALID/RVALID hold stability until peer ready
            if ($past(bvalid) && !$past(s_axil_bready))
                assert(bvalid);
            if ($past(rvalid) && !$past(s_axil_rready)) begin
                assert(rvalid);
                assert(rdata == $past(rdata));
            end

            // P7: AXI4-Lite Secret Non-Interference — rdata ONLY returns defined CSR fields
            //     (never secret output bytes or RNG bytes)
            if ($past(s_axil_arvalid && arready)) begin
                assert(rvalid);
                case ($past(s_axil_araddr[5:2]))
                    4'h0: assert(rdata[31:4] == 28'd0 && rdata[1:0] == 2'b00); // CTRL
                    4'h1: assert(rdata[31:7] == 25'd0 && rdata[6] == 1'b0);    // STATUS (TEST_DET=0)
                    4'h3: assert(rdata == 32'h0203_1024);                      // VERSION
                    default: assert(rdata == 32'd0);
                endcase
            end

            // P8: Production RNG fault during active RNG phase latches entropy_fault & triggers abort
            if ($past(dut.u_mlkem.active) && !$past(dut.u_mlkem.core_done) &&
                !($past(dut.start_pulse) && $past(dut.u_mlkem.core_sr)) &&
                $past(dut.u_mlkem.use_rng) && $past(rng_fault)) begin
                assert(dut.u_mlkem.entropy_fault);
                assert(dut.u_mlkem.rng_abort);
                assert(dut.u_mlkem.core_abort);
            end
        end
    end
endmodule
`default_nettype wire
