`timescale 1ns/1ps
`default_nettype none
// Standard AXI4-Lite Control + AXI4-Stream Data SoC Wrapper for PolyCrypto (NIST FIPS 203 ML-KEM-1024).
//
// Register Map (AXI4-Lite, 32-bit, byte-addressed):
//   0x00 CTRL      (RW)  : [0]=START (W1P), [1]=ABORT_ZEROIZE (W1P), [3:2]=OPERATION (0:KG,1:ENC,2:DEC,3:ZERO)
//   0x04 STATUS    (RO)  : [0]=START_READY, [1]=BUSY, [2]=DONE_STICKY, [3]=ERROR_STICKY,
//                          [4]=TIMEOUT_FAULT, [5]=ENTROPY_FAULT, [6]=TEST_DET_MODE
//   0x08 IRQ_CLEAR (W1C) : [0]=Clear DONE_STICKY & ERROR_STICKY
//   0x0C VERSION   (RO)  : 32'h0203_1024 (FIPS 203 ML-KEM-1024)
//
// Data Channels (Strict Public / Secret Separation Preserved):
//   - s_axis_in_*  : 8-bit AXI4-Stream Slave  (ek / dk / ct input; or seeds when TEST_DETERMINISTIC=1)
//   - m_axis_pub_* : 8-bit AXI4-Stream Master (ek / ct public outputs only)
//   - m_axis_sec_* : 8-bit AXI4-Stream Master (dk / ss isolated secret outputs only)
//   - rng_*        : Dedicated hardware TRNG/DRBG port (never exposed to AXI4-Lite)
module mlkem_axi_wrapper #(
    parameter integer IMPL               = 1,
    parameter integer TEST_DETERMINISTIC = 0,
    parameter integer LOAD_TIMEOUT       = 16384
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

    // Interrupt (active-high level: done_sticky | error_sticky)
    output wire        irq,

    // Dedicated Hardware Entropy Interface (TEST_DETERMINISTIC == 0)
    input  wire        rng_valid,
    input  wire [7:0]  rng_data,
    input  wire        rng_fault,
    output wire        rng_ready,

    // AXI4-Stream Input (Public / Command Stream)
    input  wire        s_axis_in_tvalid,
    input  wire [7:0]  s_axis_in_tdata,
    input  wire        s_axis_in_tlast,
    output wire        s_axis_in_tready,

    // AXI4-Stream Public Output (ek, ct)
    output wire        m_axis_pub_tvalid,
    output wire [7:0]  m_axis_pub_tdata,
    output wire        m_axis_pub_tlast,
    input  wire        m_axis_pub_tready,

    // Isolated AXI4-Stream Secret Output (dk, ss)
    output wire        m_axis_sec_tvalid,
    output wire [7:0]  m_axis_sec_tdata,
    output wire        m_axis_sec_tlast,
    input  wire        m_axis_sec_tready
);
    localparam [31:0] CORE_VERSION = 32'h0203_1024;
    localparam        TEST_DET_BIT = (TEST_DETERMINISTIC != 0) ? 1'b1 : 1'b0;

    // CSR registers
    reg        start_pulse;
    reg        abort_pulse;
    reg [1:0]  op_reg;
    reg        done_sticky;
    reg        error_sticky;

    // AXI4-Lite write channel latches (supports decoupled AW/W handshakes)
    reg        aw_seen;
    reg [5:0]  aw_addr_lat;
    reg        w_seen;
    reg [31:0] w_data_lat;
    reg [3:0]  w_strb_lat;

    wire       core_start_ready;
    wire       core_busy;
    wire       core_done;
    wire       core_error;
    wire       core_timeout_fault;
    wire       core_entropy_fault;

    assign s_axil_bresp = 2'b00; // OKAY
    assign s_axil_rresp = 2'b00; // OKAY
    assign irq          = done_sticky | error_sticky;

    wire [31:0] status_word = {
        25'd0,
        TEST_DET_BIT,
        core_entropy_fault,
        core_timeout_fault,
        error_sticky,
        done_sticky,
        core_busy,
        core_start_ready
    };

    wire [31:0] ctrl_word = {28'd0, op_reg, 2'b00};

    mlkem_secure_wrapper #(
        .IMPL              (IMPL),
        .TEST_DETERMINISTIC(TEST_DETERMINISTIC),
        .LOAD_TIMEOUT      (LOAD_TIMEOUT)
    ) u_mlkem (
        .clk           (aclk),
        .rst_n         (aresetn),
        .start         (start_pulse),
        .abort         (abort_pulse),
        .operation     (op_reg),
        .start_ready   (core_start_ready),
        .busy          (core_busy),
        .in_valid      (s_axis_in_tvalid),
        .in_data       (s_axis_in_tdata),
        .in_last       (s_axis_in_tlast),
        .in_ready      (s_axis_in_tready),
        .rng_valid     (rng_valid),
        .rng_data      (rng_data),
        .rng_fault     (rng_fault),
        .rng_ready     (rng_ready),
        .pub_out_valid (m_axis_pub_tvalid),
        .pub_out_data  (m_axis_pub_tdata),
        .pub_out_last  (m_axis_pub_tlast),
        .pub_out_ready (m_axis_pub_tready),
        .sec_out_valid (m_axis_sec_tvalid),
        .sec_out_data  (m_axis_sec_tdata),
        .sec_out_last  (m_axis_sec_tlast),
        .sec_out_ready (m_axis_sec_tready),
        .done          (core_done),
        .error         (core_error),
        .timeout_fault (core_timeout_fault),
        .entropy_fault (core_entropy_fault)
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
            abort_pulse    <= 1'b0;
            op_reg         <= 2'd0;
            done_sticky    <= 1'b0;
            error_sticky   <= 1'b0;
        end else begin
            start_pulse <= 1'b0;
            abort_pulse <= 1'b0;

            if (core_done)
                done_sticky <= 1'b1;
            if (core_error)
                error_sticky <= 1'b1;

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
                if (wr_strb[0]) begin
                    case (wr_addr[5:2])
                        4'h0: begin // 0x00 CTRL
                            op_reg <= wr_data[3:2];
                            if (wr_data[1])
                                abort_pulse <= 1'b1;
                            if (wr_data[0]) begin
                                start_pulse  <= 1'b1;
                                done_sticky  <= 1'b0;
                                error_sticky <= 1'b0;
                            end
                        end
                        4'h2: begin // 0x08 IRQ_CLEAR
                            if (wr_data[0]) begin
                                done_sticky  <= 1'b0;
                                error_sticky <= 1'b0;
                            end
                        end
                        default: ;
                    endcase
                end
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
                    4'h3:    s_axil_rdata <= CORE_VERSION;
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

        // AXI4-Lite responses always OKAY
        assert(s_axil_bresp == 2'b00);
        assert(s_axil_rresp == 2'b00);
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

            // AXI4-Lite Secret Non-Interference: rdata ONLY returns defined CSR words
            if ($past(s_axil_arvalid && s_axil_arready)) begin
                assert(s_axil_rvalid);
                case ($past(s_axil_araddr[5:2]))
                    4'h0: assert(s_axil_rdata[31:4] == 28'd0 && s_axil_rdata[1:0] == 2'b00);
                    4'h1: assert(s_axil_rdata[31:7] == 25'd0 && s_axil_rdata[6] == TEST_DET_BIT);
                    4'h3: assert(s_axil_rdata == CORE_VERSION);
                    default: assert(s_axil_rdata == 32'd0);
                endcase
            end
        end
    end
`endif
endmodule
`default_nettype wire
