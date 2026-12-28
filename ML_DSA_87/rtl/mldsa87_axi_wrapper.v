`timescale 1ns/1ps
`default_nettype none
// Standard AXI4-Lite Control + AXI4-Stream Data SoC Wrapper for NIST FIPS 204 ML-DSA-87.
//
// Register Map (AXI4-Lite, 32-bit, byte-addressed):
//   0x00 CTRL      (RW)  : [0]=START (W1P), [1]=ZEROIZE_REQ (W1P), [3:2]=OP (0:KG,1:SIGN,2:VER,3:ZERO),
//                          [4]=PURE_MODE (default 1), [5]=SIGN_DETERMINISTIC
//   0x04 STATUS    (RO)  : [0]=READY (~busy), [1]=BUSY, [2]=DONE_STICKY, [3]=VERIFY_OK,
//                          [4]=ZEROIZED, [5]=FAULT_LATCHED, [6]=TEST_DET_MODE
//   0x08 LENGTHS   (RW)  : [7:0]=CTX_LEN (0..255), [20:8]=MSG_LEN (0..8191)
//   0x0C IRQ_CLEAR (W1C) : [0]=Clear DONE_STICKY
//   0x10 VERSION   (RO)  : 32'h0204_0087 (FIPS 204 ML-DSA-87)
//
// Data Channels (Strict Public / Secret Separation Preserved):
//   - s_axis_in_*  : 8-bit AXI4-Stream Slave  (sk/pk/sig/ctx/msg input)
//   - m_axis_pub_* : 8-bit AXI4-Stream Master (pk, sig public outputs only)
//   - m_axis_sec_* : 8-bit AXI4-Stream Master (sk isolated secret output only)
//   - rng_*        : Dedicated hardware TRNG/DRBG port (never exposed to AXI4-Lite)
module mldsa87_axi_wrapper #(
    parameter integer TEST_DETERMINISTIC = 0
)(
    input  wire        aclk,
    input  wire        aresetn,

    // AXI4-Lite Slave Control Interface
    input  wire [5:0]  s_axil_awaddr,
    input  wire        s_axil_awvalid,
    output reg         s_axil_awready,
    input  wire [31:0] s_axil_wdata,
    input  wire [3:0]  s_axil_wstrb,
    input  wire        s_axil_wvalid,
    output reg         s_axil_wready,
    output wire [1:0]  s_axil_bresp,
    output reg         s_axil_bvalid,
    input  wire        s_axil_bready,

    input  wire [5:0]  s_axil_araddr,
    input  wire        s_axil_arvalid,
    output reg         s_axil_arready,
    output reg  [31:0] s_axil_rdata,
    output wire [1:0]  s_axil_rresp,
    output reg         s_axil_rvalid,
    input  wire        s_axil_rready,

    // Interrupt (active-high level: done_sticky | fault_latched)
    output wire        irq,

    // Dedicated Hardware Entropy Interface (TEST_DETERMINISTIC == 0)
    input  wire        rng_valid,
    input  wire [7:0]  rng_data,
    output wire        rng_ready,
    input  wire        rng_fault,

    // AXI4-Stream Input (sk / pk / sig / ctx / msg)
    input  wire        s_axis_in_tvalid,
    input  wire [7:0]  s_axis_in_tdata,
    output wire        s_axis_in_tready,

    // AXI4-Stream Public Output (pk, sig)
    output wire        m_axis_pub_tvalid,
    output wire [7:0]  m_axis_pub_tdata,
    input  wire        m_axis_pub_tready,

    // Isolated AXI4-Stream Secret Output (sk only)
    output wire        m_axis_sec_tvalid,
    output wire [7:0]  m_axis_sec_tdata,
    input  wire        m_axis_sec_tready
);
    localparam [31:0] CORE_VERSION = 32'h0204_0087;
    localparam        TEST_DET_BIT = (TEST_DETERMINISTIC != 0) ? 1'b1 : 1'b0;

    // CSR registers
    reg        start_pulse;
    reg        zeroize_pulse;
    reg [1:0]  op_reg;
    reg        pure_reg;
    reg        det_reg;
    reg [7:0]  ctx_len_reg;
    reg [12:0] msg_len_reg;
    reg        done_sticky;

    // AXI4-Lite write channel latches (supports decoupled AW/W handshakes)
    reg        aw_seen;
    reg [5:0]  aw_addr_lat;
    reg        w_seen;
    reg [31:0] w_data_lat;
    reg [3:0]  w_strb_lat;

    wire       core_busy;
    wire       core_done;
    wire       core_vok;
    wire       core_zeroized;
    wire       core_fault;

    assign s_axil_bresp = 2'b00; // OKAY
    assign s_axil_rresp = 2'b00; // OKAY
    assign irq          = done_sticky | core_fault;

    wire [31:0] ctrl_word    = {26'd0, det_reg, pure_reg, op_reg, 2'b00};
    wire [31:0] lengths_word = {11'd0, msg_len_reg, ctx_len_reg};
    wire [31:0] status_word  = {
        25'd0,
        TEST_DET_BIT,
        core_fault,
        core_zeroized,
        core_vok,
        done_sticky,
        core_busy,
        ~core_busy
    };

    mldsa87_secure_wrapper #(
        .TEST_DETERMINISTIC(TEST_DETERMINISTIC)
    ) u_mldsa (
        .clk                (aclk),
        .rst_n              (aresetn),
        .start              (start_pulse),
        .op                 (op_reg),
        .pure_mode          (pure_reg),
        .sign_deterministic (det_reg),
        .ctx_len            (ctx_len_reg),
        .msg_len            (msg_len_reg),
        .zeroize_req        (zeroize_pulse),
        .busy               (core_busy),
        .done               (core_done),
        .verify_ok          (core_vok),
        .zeroized           (core_zeroized),
        .fault_latched      (core_fault),
        .rng_valid          (rng_valid),
        .rng_data           (rng_data),
        .rng_ready          (rng_ready),
        .rng_fault          (rng_fault),
        .in_valid           (s_axis_in_tvalid),
        .in_data            (s_axis_in_tdata),
        .in_ready           (s_axis_in_tready),
        .pub_out_valid      (m_axis_pub_tvalid),
        .pub_out_data       (m_axis_pub_tdata),
        .pub_out_ready      (m_axis_pub_tready),
        .sec_out_valid      (m_axis_sec_tvalid),
        .sec_out_data       (m_axis_sec_tdata),
        .sec_out_ready      (m_axis_sec_tready)
    );

    wire aw_fire = s_axil_awvalid && s_axil_awready;
    wire w_fire  = s_axil_wvalid  && s_axil_wready;
    wire wr_exec = (aw_seen || aw_fire) && (w_seen || w_fire) && !s_axil_bvalid;
    wire [5:0]  wr_addr = aw_seen ? aw_addr_lat : s_axil_awaddr;
    wire [31:0] wr_data = w_seen  ? w_data_lat  : s_axil_wdata;
    wire [3:0]  wr_strb = w_seen  ? w_strb_lat  : s_axil_wstrb;

    always @(posedge aclk) begin
        if (!aresetn) begin
            s_axil_awready <= 1'b1;
            s_axil_wready  <= 1'b1;
            s_axil_bvalid  <= 1'b0;
            s_axil_arready <= 1'b1;
            s_axil_rdata   <= 32'd0;
            s_axil_rvalid  <= 1'b0;
            aw_seen        <= 1'b0;
            aw_addr_lat    <= 6'd0;
            w_seen         <= 1'b0;
            w_data_lat     <= 32'd0;
            w_strb_lat     <= 4'd0;
            start_pulse    <= 1'b0;
            zeroize_pulse  <= 1'b0;
            op_reg         <= 2'd0;
            pure_reg       <= 1'b1;
            det_reg        <= 1'b0;
            ctx_len_reg    <= 8'd0;
            msg_len_reg    <= 13'd0;
            done_sticky    <= 1'b0;
        end else begin
            start_pulse   <= 1'b0;
            zeroize_pulse <= 1'b0;

            if (core_done)
                done_sticky <= 1'b1;

            // AXI4-Lite Write channel
            if (aw_fire) begin
                aw_seen        <= 1'b1;
                aw_addr_lat    <= s_axil_awaddr;
                s_axil_awready <= 1'b0;
            end
            if (w_fire) begin
                w_seen        <= 1'b1;
                w_data_lat    <= s_axil_wdata;
                w_strb_lat    <= s_axil_wstrb;
                s_axil_wready <= 1'b0;
            end

            if (wr_exec) begin
                aw_seen       <= 1'b0;
                w_seen        <= 1'b0;
                s_axil_bvalid <= 1'b1;
                case (wr_addr[5:2])
                    4'h0: if (wr_strb[0]) begin // 0x00 CTRL
                        op_reg   <= wr_data[3:2];
                        pure_reg <= wr_data[4];
                        det_reg  <= wr_data[5];
                        if (wr_data[1]) begin
                            zeroize_pulse <= 1'b1;
                            done_sticky   <= 1'b0;
                        end
                        if (wr_data[0]) begin
                            start_pulse <= 1'b1;
                            done_sticky <= 1'b0;
                        end
                    end
                    4'h2: begin // 0x08 LENGTHS
                        if (wr_strb[0]) ctx_len_reg        <= wr_data[7:0];
                        if (wr_strb[1]) msg_len_reg[7:0]   <= wr_data[15:8];
                        if (wr_strb[2]) msg_len_reg[12:8]  <= wr_data[20:16];
                    end
                    4'h3: if (wr_strb[0]) begin // 0x0C IRQ_CLEAR
                        if (wr_data[0])
                            done_sticky <= 1'b0;
                    end
                    default: ;
                endcase
            end else if (s_axil_bvalid && s_axil_bready) begin
                s_axil_bvalid  <= 1'b0;
                s_axil_awready <= 1'b1;
                s_axil_wready  <= 1'b1;
            end

            // AXI4-Lite Read channel
            if (s_axil_arvalid && s_axil_arready) begin
                s_axil_arready <= 1'b0;
                s_axil_rvalid  <= 1'b1;
                case (s_axil_araddr[5:2])
                    4'h0:    s_axil_rdata <= ctrl_word;
                    4'h1:    s_axil_rdata <= status_word;
                    4'h2:    s_axil_rdata <= lengths_word;
                    4'h4:    s_axil_rdata <= CORE_VERSION;
                    default: s_axil_rdata <= 32'd0;
                endcase
            end else if (s_axil_rvalid && s_axil_rready) begin
                s_axil_rvalid  <= 1'b0;
                s_axil_arready <= 1'b1;
            end
        end
    end

`ifdef FORMAL
    reg f_past_valid = 1'b0;
    always @(posedge aclk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!aresetn);

        // AXI4-Lite responses always OKAY & latched fault raises IRQ
        assert(s_axil_bresp == 2'b00);
        assert(s_axil_rresp == 2'b00);
        if (core_fault)
            assert(irq);
    end

    always @(posedge aclk) begin
        if (f_past_valid) begin
            // Inductive AXI4-Lite FSM state invariants
            assert(!(aw_seen && s_axil_awready));
            assert(!(w_seen  && s_axil_wready));
            assert(!(s_axil_bvalid && (s_axil_awready || s_axil_wready)));
            assert(!(s_axil_bvalid && (aw_seen || w_seen)));
            assert(!(s_axil_rvalid && s_axil_arready));
        end

        if (f_past_valid && $past(aresetn) && aresetn) begin
            // AXI4-Lite BVALID/RVALID hold stability under backpressure
            if ($past(s_axil_bvalid) && !$past(s_axil_bready))
                assert(s_axil_bvalid);
            if ($past(s_axil_rvalid) && !$past(s_axil_rready)) begin
                assert(s_axil_rvalid);
                assert(s_axil_rdata == $past(s_axil_rdata));
            end

            // AXI4-Lite Secret Non-Interference: rdata ONLY exposes legal CSR words
            if ($past(s_axil_arvalid && s_axil_arready)) begin
                assert(s_axil_rvalid);
                case ($past(s_axil_araddr[5:2]))
                    4'h0: assert(s_axil_rdata[31:6] == 26'd0 && s_axil_rdata[1:0] == 2'b00);
                    4'h1: assert(s_axil_rdata[31:7] == 25'd0 && s_axil_rdata[6] == TEST_DET_BIT);
                    4'h2: assert(s_axil_rdata[31:21] == 11'd0);
                    4'h4: assert(s_axil_rdata == CORE_VERSION);
                    default: assert(s_axil_rdata == 32'd0);
                endcase
            end
        end
    end
`endif
endmodule
`default_nettype wire
