`timescale 1ns/1ps
`default_nettype none
// Testbench for mlkem_axi_wrapper (AXI4-Lite Control + AXI4-Stream Public/Secret Channels).
// Tests:
//   1. AXI4-Lite VERSION & STATUS CSR reads + staggered AW/W write handshakes
//   2. End-to-end KeyGen (op=0) via RNG with AXI4-Stream backpressure (tready stalls)
//      and strict public (ek -> m_axis_pub) vs secret (dk -> m_axis_sec) channel isolation
//   3. End-to-end Encaps (op=1) with s_axis_in backpressure + RNG + m_axis_sec(ss) / m_axis_pub(ct)
//   4. End-to-end Decaps (op=2) verifying byte-exact ss recovery + IRQ / IRQ_CLEAR
//   5. AXI4-Lite ABORT_ZEROIZE mid-operation + clean recovery
module tb_mlkem_axi;
    reg         aclk = 1'b0;
    reg         aresetn = 1'b0;

    // AXI4-Lite
    reg  [5:0]  awaddr = 6'd0;
    reg         awvalid = 1'b0;
    wire        awready;
    reg  [31:0] wdata = 32'd0;
    reg  [3:0]  wstrb = 4'hF;
    reg         wvalid = 1'b0;
    wire        wready;
    wire [1:0]  bresp;
    wire        bvalid;
    reg         bready = 1'b0;

    reg  [5:0]  araddr = 6'd0;
    reg         arvalid = 1'b0;
    wire        arready;
    wire [31:0] rdata;
    wire [1:0]  rresp;
    wire        rvalid;
    reg         rready = 1'b0;
    wire        irq;

    // Entropy
    reg         rng_valid = 1'b0;
    reg  [7:0]  rng_data = 8'd0;
    reg         rng_fault = 1'b0;
    wire        rng_ready;

    // AXI4-Stream I/O
    reg         in_tvalid = 1'b0;
    reg  [7:0]  in_tdata = 8'd0;
    reg         in_tlast = 1'b0;
    wire        in_tready;

    wire        pub_tvalid;
    wire [7:0]  pub_tdata;
    wire        pub_tlast;
    reg         pub_tready = 1'b0;

    wire        sec_tvalid;
    wire [7:0]  sec_tdata;
    wire        sec_tlast;
    reg         sec_tready = 1'b0;

    always #5 aclk = ~aclk;

    mlkem_axi_wrapper #(
        .IMPL              (1),
        .TEST_DETERMINISTIC(0),
        .LOAD_TIMEOUT      (16384)
    ) dut (
        .aclk              (aclk),
        .aresetn           (aresetn),
        .s_axil_awaddr     (awaddr),
        .s_axil_awvalid    (awvalid),
        .s_axil_awready    (awready),
        .s_axil_wdata      (wdata),
        .s_axil_wstrb      (wstrb),
        .s_axil_wvalid     (wvalid),
        .s_axil_wready     (wready),
        .s_axil_bresp      (bresp),
        .s_axil_bvalid     (bvalid),
        .s_axil_bready     (bready),
        .s_axil_araddr     (araddr),
        .s_axil_arvalid    (arvalid),
        .s_axil_arready    (arready),
        .s_axil_rdata      (rdata),
        .s_axil_rresp      (rresp),
        .s_axil_rvalid     (rvalid),
        .s_axil_rready     (rready),
        .irq               (irq),
        .rng_valid         (rng_valid),
        .rng_data          (rng_data),
        .rng_fault         (rng_fault),
        .rng_ready         (rng_ready),
        .s_axis_in_tvalid  (in_tvalid),
        .s_axis_in_tdata   (in_tdata),
        .s_axis_in_tlast   (in_tlast),
        .s_axis_in_tready  (in_tready),
        .m_axis_pub_tvalid (pub_tvalid),
        .m_axis_pub_tdata  (pub_tdata),
        .m_axis_pub_tlast  (pub_tlast),
        .m_axis_pub_tready (pub_tready),
        .m_axis_sec_tvalid (sec_tvalid),
        .m_axis_sec_tdata  (sec_tdata),
        .m_axis_sec_tlast  (sec_tlast),
        .m_axis_sec_tready (sec_tready)
    );

    reg [7:0] ek_buf [0:1567];
    reg [7:0] dk_buf [0:3167];
    reg [7:0] ct_buf [0:1567];
    reg [7:0] ss_enc [0:31];
    reg [7:0] ss_dec [0:31];

    integer i, stall_cnt;
    reg [31:0] csr_val;

    // AXI4-Lite staggered write (AW 1 cycle before W)
    task axil_write;
        input [5:0]  addr;
        input [31:0] data;
        begin
            @(negedge aclk);
            awaddr = addr; awvalid = 1'b1;
            wvalid = 1'b0; bready = 1'b1;
            @(posedge aclk);
            while (!awready) @(posedge aclk);
            @(negedge aclk);
            awvalid = 1'b0;
            wdata = data; wstrb = 4'hF; wvalid = 1'b1;
            @(posedge aclk);
            while (!wready) @(posedge aclk);
            @(negedge aclk);
            wvalid = 1'b0;
            while (!bvalid) @(posedge aclk);
            if (bresp !== 2'b00) begin
                $display("FAIL tb_mlkem_axi: BRESP=%b", bresp);
                $fatal(1);
            end
            @(negedge aclk);
            bready = 1'b0;
        end
    endtask

    task axil_read;
        input  [5:0]  addr;
        output [31:0] data;
        begin
            @(negedge aclk);
            araddr = addr; arvalid = 1'b1; rready = 1'b1;
            @(posedge aclk);
            while (!arready) @(posedge aclk);
            @(negedge aclk);
            arvalid = 1'b0;
            while (!rvalid) @(posedge aclk);
            data = rdata;
            if (rresp !== 2'b00) begin
                $display("FAIL tb_mlkem_axi: RRESP=%b", rresp);
                $fatal(1);
            end
            @(negedge aclk);
            rready = 1'b0;
        end
    endtask

    task wait_done_irq;
        integer cyc;
        begin
            cyc = 0;
            while (!irq && cyc < 400000) begin
                @(posedge aclk);
                cyc = cyc + 1;
            end
            if (!irq) begin
                $display("FAIL tb_mlkem_axi: timeout waiting for IRQ");
                $fatal(1);
            end
            axil_read(6'h04, csr_val);
            if (!csr_val[2]) begin
                $display("FAIL tb_mlkem_axi: DONE_STICKY not set in STATUS=0x%08x", csr_val);
                $fatal(1);
            end
        end
    endtask

    initial begin
        repeat (4) @(posedge aclk);
        aresetn = 1'b1;

        // Wait for PolyCrypto RESET_SCRUB=1 parallel BRAM wipe to complete (start_ready=1, busy=0)
        csr_val = 32'd0;
        i = 0;
        while ((!csr_val[0] || csr_val[1]) && i < 10000) begin
            axil_read(6'h04, csr_val);
            i = i + 1;
        end

        // 1. CSR VERSION & STATUS check
        axil_read(6'h0C, csr_val);
        if (csr_val !== 32'h0203_1024) begin
            $display("FAIL tb_mlkem_axi: VERSION=0x%08x exp=0x02031024", csr_val);
            $finish;
        end
        axil_read(6'h04, csr_val);
        if (!csr_val[0] || csr_val[1] || csr_val[6]) begin
            $display("FAIL tb_mlkem_axi: init STATUS=0x%08x", csr_val);
            $finish;
        end
        $display("  [1/5] AXI4-Lite CSR   PASS (VERSION=0x02031024, PROD mode)");

        // 2. KeyGen (op=0) via RNG + AXI4-Stream backpressure
        axil_write(6'h00, 32'h0000_0001); // op=0, START=1
        for (i = 0; i < 64; i = i + 1) begin
            @(negedge aclk);
            while (!rng_ready) begin
                rng_valid = 1'b0;
                @(posedge aclk);
                @(negedge aclk);
            end
            rng_valid = 1'b1;
            rng_data  = (i[7:0] ^ 8'h5A);
            @(posedge aclk);
        end
        @(negedge aclk); rng_valid = 1'b0;

        // Receive ek (1568B) on m_axis_pub with backpressure every 3rd cycle
        i = 0; stall_cnt = 0;
        while (i < 1568) begin
            @(negedge aclk);
            pub_tready = (stall_cnt % 3 != 0);
            sec_tready = 1'b0;
            #1;
            if (sec_tvalid) begin
                $display("FAIL tb_mlkem_axi: sec_tvalid asserted during ek!");
                $fatal(1);
            end
            if (pub_tvalid && pub_tready) begin
                ek_buf[i] = pub_tdata;
                if (pub_tlast !== (i == 1567)) begin
                    $display("FAIL tb_mlkem_axi: pub_tlast mismatch at ek[%0d]", i);
                    $fatal(1);
                end
                i = i + 1;
            end
            stall_cnt = stall_cnt + 1;
            @(posedge aclk);
        end
        // Receive dk (3168B) on m_axis_sec with backpressure
        i = 0; stall_cnt = 0;
        while (i < 3168) begin
            @(negedge aclk);
            pub_tready = 1'b0;
            sec_tready = (stall_cnt % 4 != 0);
            #1;
            if (pub_tvalid) begin
                $display("FAIL tb_mlkem_axi: pub_tvalid asserted during dk!");
                $fatal(1);
            end
            if (sec_tvalid && sec_tready) begin
                dk_buf[i] = sec_tdata;
                if (sec_tlast !== (i == 3167)) begin
                    $display("FAIL tb_mlkem_axi: sec_tlast mismatch at dk[%0d]", i);
                    $fatal(1);
                end
                i = i + 1;
            end
            stall_cnt = stall_cnt + 1;
            @(posedge aclk);
        end
        @(negedge aclk); pub_tready = 1'b0; sec_tready = 1'b0;
        wait_done_irq();
        axil_write(6'h08, 32'h0000_0001); // IRQ_CLEAR
        if (irq) begin $display("FAIL tb_mlkem_axi: IRQ not cleared"); $fatal(1); end
        $display("  [2/5] AXI KeyGen      PASS (1568B ek->pub, 3168B dk->sec w/ tready stalls)");

        // 3. Encaps (op=1): feed ek on s_axis_in (with valid gaps) + 32B m on RNG
        axil_write(6'h00, 32'h0000_0005); // op=1 (bits[3:2]=01), START=1
        i = 0;
        while (i < 1568) begin
            @(negedge aclk);
            if ((i % 7) == 0) begin
                in_tvalid = 1'b0;
                @(posedge aclk);
                @(negedge aclk);
            end
            while (!in_tready) begin
                in_tvalid = 1'b0;
                @(posedge aclk);
                @(negedge aclk);
            end
            in_tvalid = 1'b1;
            in_tdata  = ek_buf[i];
            in_tlast  = (i == 1567);
            @(posedge aclk);
            i = i + 1;
        end
        @(negedge aclk); in_tvalid = 1'b0; in_tlast = 1'b0;
        for (i = 0; i < 32; i = i + 1) begin
            @(negedge aclk);
            while (!rng_ready) begin
                rng_valid = 1'b0;
                @(posedge aclk);
                @(negedge aclk);
            end
            rng_valid = 1'b1;
            rng_data  = (i[7:0] ^ 8'hC3);
            @(posedge aclk);
        end
        @(negedge aclk); rng_valid = 1'b0;

        // Encaps outputs 32B ss on m_axis_sec then 1568B ct on m_axis_pub
        i = 0;
        while (i < 32) begin
            @(negedge aclk); sec_tready = 1'b1; pub_tready = 1'b0; #1;
            if (sec_tvalid) begin
                ss_enc[i] = sec_tdata;
                i = i + 1;
            end
            @(posedge aclk);
        end
        i = 0;
        while (i < 1568) begin
            @(negedge aclk); sec_tready = 1'b0; pub_tready = 1'b1; #1;
            if (pub_tvalid) begin
                ct_buf[i] = pub_tdata;
                i = i + 1;
            end
            @(posedge aclk);
        end
        @(negedge aclk); pub_tready = 1'b0; sec_tready = 1'b0;
        wait_done_irq();
        axil_write(6'h08, 32'h0000_0001);
        $display("  [3/5] AXI Encaps      PASS (32B ss->sec, 1568B ct->pub)");

        // 4. Decaps (op=2): feed dk(3168B) || ct(1568B) on s_axis_in -> verify ss matches!
        axil_write(6'h00, 32'h0000_0009); // op=2 (bits[3:2]=10), START=1
        for (i = 0; i < 4736; i = i + 1) begin
            @(negedge aclk);
            while (!in_tready) begin
                in_tvalid = 1'b0;
                @(posedge aclk);
                @(negedge aclk);
            end
            in_tvalid = 1'b1;
            in_tdata  = (i < 3168) ? dk_buf[i] : ct_buf[i - 3168];
            in_tlast  = (i == 4735);
            @(posedge aclk);
        end
        @(negedge aclk); in_tvalid = 1'b0; in_tlast = 1'b0;

        i = 0;
        while (i < 32) begin
            @(negedge aclk); sec_tready = 1'b1; pub_tready = 1'b0; #1;
            if (pub_tvalid) begin $display("FAIL tb_mlkem_axi: pub_tvalid during Decaps"); $fatal(1); end
            if (sec_tvalid) begin
                ss_dec[i] = sec_tdata;
                if (sec_tdata !== ss_enc[i]) begin
                    $display("FAIL tb_mlkem_axi: ss mismatch at [%0d]: dec=%02x enc=%02x", i, sec_tdata, ss_enc[i]);
                    $fatal(1);
                end
                i = i + 1;
            end
            @(posedge aclk);
        end
        @(negedge aclk); sec_tready = 1'b0;
        wait_done_irq();
        axil_write(6'h08, 32'h0000_0001);
        $display("  [4/5] AXI Decaps      PASS (32B ss byte-exact match + IRQ_CLEAR)");

        // 5. ABORT_ZEROIZE mid-KeyGen -> clean idle recovery
        axil_write(6'h00, 32'h0000_0001); // start KeyGen
        repeat (20) @(posedge aclk);
        axil_write(6'h00, 32'h0000_0002); // ABORT_ZEROIZE
        wait_done_irq();
        csr_val = 32'd0;
        i = 0;
        while ((!csr_val[0] || csr_val[1]) && i < 10000) begin
            axil_read(6'h04, csr_val);
            i = i + 1;
        end
        if (!csr_val[0] || csr_val[1]) begin
            $display("FAIL tb_mlkem_axi: post-abort STATUS=0x%08x", csr_val);
            $finish;
        end
        $display("  [5/5] AXI Abort/Wipe  PASS (mid-op ABORT_ZEROIZE -> clean ready)");

        $display("PASS tb_mlkem_axi: ML-KEM-1024 AXI4-Lite + AXI4-Stream SoC wrapper verified!");
        $finish;
    end
endmodule
`default_nettype wire
