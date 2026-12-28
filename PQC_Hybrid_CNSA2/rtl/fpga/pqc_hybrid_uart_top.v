`timescale 1ns/1ps
`default_nettype none
// Streaming UART Bridge for PQC Hybrid CNSA 2.0 (ML-KEM-1024 + AES-256-GCM).
//
// Binary Protocol (115200 8N1, Host -> FPGA starts with 0xA5, CMD):
//   0x01 PING        : -> [0x5A, 0x01, status_byte]
//   0x10 KEM_KEYGEN  : + 64B (d||z) -> [0x5A, 0x10, status] (+ 1568B ek + 3168B dk on ok)
//   0x11 KEM_ENCAPS  : + 1568B ek + 32B m -> [0x5A, 0x11, status] (+ 1568B ct on ok; ss stays internal!)
//   0x12 KEM_DECAPS  : + 3168B dk + 1568B ct -> [0x5A, 0x12, status] (ss stays internal!)
//   0x20 GCM_ENCRYPT : + 12B IV + 2B aad_len(BE) + 2B pt_len(BE) + AAD + PT
//                      -> [0x5A, 0x20, 0x00] + CT(pt_len) + Tag(16B)  (or [0x5A, 0x20, 0xFF] if no key)
//   0x21 GCM_DECRYPT : + 12B IV + 2B aad_len(BE) + 2B ct_len(BE) + 16B exp_tag + AAD + CT
//                      -> [0x5A, 0x21, 0x00] + PT(ct_len) + auth(1B: 0x01=OK, 0x00=FAIL)
//   0x30 SYS_ZEROIZE : -> wipes AES-256-GCM + ML-KEM-1024 -> [0x5A, 0x30, 0x00]
//
// Security invariant: ML-KEM shared secret (ss) NEVER touches UART TX.
module pqc_hybrid_uart_top #(
    parameter integer IMPL         = 1,
    parameter integer CLKS_PER_BIT = 868,          // 100 MHz / 115200 baud
    parameter integer LOAD_TIMEOUT = 100_000_000   // 1.0 s @ 100 MHz (override small in sim)
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        panic_zeroize,  // synchronous active-high hardware wipe request
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire [15:0] status_leds
);
    // -------------------------------------------------------------------------
    // UART PHY + 64-byte circular RX FIFO (zero byte loss during full-duplex)
    // -------------------------------------------------------------------------
    wire [7:0] rx_phy_data;
    wire       rx_phy_valid;
    reg        tx_start;
    reg  [7:0] tx_data;
    wire       tx_busy;

    hybrid_uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
        .clk(clk), .rst_n(rst_n), .rx(uart_rx),
        .rx_data(rx_phy_data), .rx_valid(rx_phy_valid)
    );

    hybrid_uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
        .clk(clk), .rst_n(rst_n), .tx_start(tx_start), .tx_data(tx_data),
        .tx(uart_tx), .tx_busy(tx_busy)
    );

    reg [7:0] rx_fifo [0:63];
    reg [5:0] rx_wr_ptr, rx_rd_ptr;
    reg [6:0] rx_count;
    reg       rx_overflow;

    wire       rx_avail = (rx_count != 7'd0);
    wire [7:0] rx_head  = rx_fifo[rx_rd_ptr];
    reg        rx_pop;

    // -------------------------------------------------------------------------
    // Hybrid Core Signals
    // -------------------------------------------------------------------------
    reg         sys_zeroize;
    reg         kem_start, kem_abort;
    reg  [1:0]  kem_operation;
    wire        kem_start_ready, kem_busy, kem_done, kem_error;
    wire        kem_timeout_fault, kem_entropy_fault;

    reg         kem_in_valid, kem_in_last;
    reg  [7:0]  kem_in_data;
    wire        kem_in_ready;

    reg         rng_valid;
    reg  [7:0]  rng_data;
    wire        rng_ready;

    wire        pub_out_valid, pub_out_last;
    wire [7:0]  pub_out_data;
    reg         pub_out_ready;

    wire        dk_out_valid, dk_out_last;
    wire [7:0]  dk_out_data;
    reg         dk_out_ready;

    reg         gcm_start, gcm_mode_dec, gcm_has_aad, gcm_has_data;
    reg  [95:0] gcm_iv;
    reg [127:0] gcm_exp_tag;
    wire        gcm_ready, gcm_busy, gcm_done, gcm_key_loaded, gcm_key_err;

    reg [127:0] s_axis_tdata;
    reg  [15:0] s_axis_tkeep;
    reg         s_axis_tlast, s_axis_tuser, s_axis_tvalid;
    wire        s_axis_tready;

    wire [127:0] m_axis_tdata;
    wire  [15:0] m_axis_tkeep;
    wire         m_axis_tlast, m_axis_tvalid;
    reg          m_axis_tready;

    wire [127:0] gcm_tag_out;
    wire         gcm_tag_valid, gcm_auth_ok, gcm_auth_fail;

    pqc_cnsa2_hybrid_top #(
        .IMPL              (IMPL),
        .TEST_DETERMINISTIC(0),
        .LOAD_TIMEOUT      (LOAD_TIMEOUT)
    ) u_hybrid (
        .clk              (clk),
        .rst_n            (rst_n),
        .sys_zeroize      (sys_zeroize),
        .kem_start        (kem_start),
        .kem_abort        (kem_abort),
        .kem_operation    (kem_operation),
        .kem_start_ready  (kem_start_ready),
        .kem_busy         (kem_busy),
        .kem_done         (kem_done),
        .kem_error        (kem_error),
        .kem_timeout_fault(kem_timeout_fault),
        .kem_entropy_fault(kem_entropy_fault),
        .kem_in_valid     (kem_in_valid),
        .kem_in_data      (kem_in_data),
        .kem_in_last      (kem_in_last),
        .kem_in_ready     (kem_in_ready),
        .rng_valid        (rng_valid),
        .rng_data         (rng_data),
        .rng_fault        (1'b0),
        .rng_ready        (rng_ready),
        .pub_out_valid    (pub_out_valid),
        .pub_out_data     (pub_out_data),
        .pub_out_last     (pub_out_last),
        .pub_out_ready    (pub_out_ready),
        .dk_out_valid     (dk_out_valid),
        .dk_out_data      (dk_out_data),
        .dk_out_last      (dk_out_last),
        .dk_out_ready     (dk_out_ready),
        .gcm_start        (gcm_start),
        .gcm_mode_dec     (gcm_mode_dec),
        .gcm_has_aad      (gcm_has_aad),
        .gcm_has_data     (gcm_has_data),
        .gcm_iv           (gcm_iv),
        .gcm_exp_tag      (gcm_exp_tag),
        .gcm_ready        (gcm_ready),
        .gcm_busy         (gcm_busy),
        .gcm_done         (gcm_done),
        .gcm_key_loaded   (gcm_key_loaded),
        .gcm_key_err      (gcm_key_err),
        .s_axis_tdata     (s_axis_tdata),
        .s_axis_tkeep     (s_axis_tkeep),
        .s_axis_tlast     (s_axis_tlast),
        .s_axis_tuser     (s_axis_tuser),
        .s_axis_tvalid    (s_axis_tvalid),
        .s_axis_tready    (s_axis_tready),
        .m_axis_tdata     (m_axis_tdata),
        .m_axis_tkeep     (m_axis_tkeep),
        .m_axis_tlast     (m_axis_tlast),
        .m_axis_tvalid    (m_axis_tvalid),
        .m_axis_tready    (m_axis_tready),
        .gcm_tag_out      (gcm_tag_out),
        .gcm_tag_valid    (gcm_tag_valid),
        .gcm_auth_ok      (gcm_auth_ok),
        .gcm_auth_fail    (gcm_auth_fail)
    );

    // -------------------------------------------------------------------------
    // Command & Streaming Controller FSM
    // -------------------------------------------------------------------------
    localparam [4:0]
        S_IDLE         = 5'd0,
        S_CMD          = 5'd1,
        S_TX_HDR       = 5'd2,
        S_KEM_LAUNCH   = 5'd3,
        S_KEM_FEED     = 5'd4,
        S_KEM_WAIT_OUT = 5'd5,
        S_KEM_DRAIN    = 5'd6,
        S_KEM_WAIT_END = 5'd7,
        S_GCM_HDR      = 5'd8,
        S_GCM_START    = 5'd9,
        S_GCM_AAD_RX   = 5'd10,
        S_GCM_AAD_PUSH = 5'd11,
        S_GCM_DAT_RX   = 5'd12,
        S_GCM_DAT_PUSH = 5'd13,
        S_GCM_DAT_WAIT = 5'd14,
        S_GCM_DAT_TX   = 5'd15,
        S_GCM_WAIT_FIN = 5'd16,
        S_GCM_TRAILER  = 5'd17,
        S_ZEROIZE_WAIT = 5'd18;

    reg [4:0]   state, next_after_hdr;
    reg [7:0]   cur_cmd, resp_status;
    reg [1:0]   hdr_idx;
    reg [12:0]  kem_cnt, kem_in_limit, kem_rng_limit;
    reg         kem_seen_done, kem_seen_err, kem_hdr_sent;

    reg [5:0]   gcm_hdr_cnt;
    reg [15:0]  aad_rem, data_rem;
    reg [3:0]   blk_idx;
    reg [4:0]   cur_blk_bytes, out_tx_idx, out_tx_len;
    reg [127:0] blk_buf, out_buf, tag_cap;
    reg [15:0]  blk_keep;
    reg         cur_blk_last;
    reg         gcm_seen_done, gcm_auth_ok_cap, gcm_auth_fail_cap;
    reg [4:0]   tr_idx;

    reg         last_auth_ok, last_auth_fail, last_kem_err;
    reg [25:0]  hb_cnt;

    wire [7:0] status_byte = {
        rx_overflow,
        gcm_key_err,
        last_kem_err,
        last_auth_fail,
        last_auth_ok,
        gcm_key_loaded,
        gcm_ready,
        kem_start_ready
    };

    assign status_leds = {
        cur_cmd[3:0],
        state[3:0],
        (last_kem_err | gcm_key_err | rx_overflow),
        last_auth_fail,
        last_auth_ok,
        gcm_busy,
        gcm_key_loaded,
        kem_busy,
        kem_start_ready,
        hb_cnt[25]
    };

    // Combinational handshakes for KEM feed/drain & RX FIFO pop
    wire tx_can_send = (!tx_busy && !tx_start);

    always @* begin
        rx_pop        = 1'b0;
        kem_in_valid  = 1'b0;
        kem_in_data   = 8'd0;
        kem_in_last   = 1'b0;
        rng_valid     = 1'b0;
        rng_data      = 8'd0;
        pub_out_ready = 1'b0;
        dk_out_ready  = 1'b0;

        case (state)
            S_IDLE, S_CMD, S_GCM_HDR, S_GCM_AAD_RX, S_GCM_DAT_RX: begin
                if (rx_avail) rx_pop = 1'b1;
            end
            S_KEM_FEED: begin
                if (kem_cnt < kem_in_limit) begin
                    if (rx_avail && kem_in_ready) begin
                        kem_in_valid = 1'b1;
                        kem_in_data  = rx_head;
                        kem_in_last  = (kem_cnt == (kem_in_limit - 13'd1));
                        rx_pop       = 1'b1;
                    end
                end else if (kem_cnt < kem_rng_limit) begin
                    if (rx_avail && rng_ready) begin
                        rng_valid = 1'b1;
                        rng_data  = rx_head;
                        rx_pop    = 1'b1;
                    end
                end
            end
            S_KEM_DRAIN: begin
                if (tx_can_send) begin
                    if (pub_out_valid)     pub_out_ready = 1'b1;
                    else if (dk_out_valid) dk_out_ready  = 1'b1;
                end
            end
            default: ;
        endcase
    end

    // RX FIFO management (reset also clears on panic_zeroize)
    wire fifo_clear = (!rst_n) || panic_zeroize || sys_zeroize;
    always @(posedge clk) begin
        if (fifo_clear) begin
            rx_wr_ptr   <= 6'd0;
            rx_rd_ptr   <= 6'd0;
            rx_count    <= 7'd0;
            rx_overflow <= 1'b0;
        end else begin
            case ({rx_phy_valid, rx_pop})
                2'b10: begin
                    if (rx_count < 7'd64) begin
                        rx_fifo[rx_wr_ptr] <= rx_phy_data;
                        rx_wr_ptr          <= rx_wr_ptr + 6'd1;
                        rx_count           <= rx_count + 7'd1;
                    end else begin
                        rx_overflow <= 1'b1;
                    end
                end
                2'b01: begin
                    rx_rd_ptr <= rx_rd_ptr + 6'd1;
                    rx_count  <= rx_count - 7'd1;
                end
                2'b11: begin
                    rx_fifo[rx_wr_ptr] <= rx_phy_data;
                    rx_wr_ptr          <= rx_wr_ptr + 6'd1;
                    rx_rd_ptr          <= rx_rd_ptr + 6'd1;
                end
                default: ;
            endcase
        end
    end

    // Main controller FSM
    always @(posedge clk) begin
        if (!rst_n) begin
            state            <= S_IDLE;
            next_after_hdr   <= S_IDLE;
            cur_cmd          <= 8'd0;
            resp_status      <= 8'd0;
            hdr_idx          <= 2'd0;
            tx_start         <= 1'b0;
            tx_data          <= 8'd0;
            sys_zeroize      <= 1'b0;
            kem_start        <= 1'b0;
            kem_abort        <= 1'b0;
            kem_operation    <= 2'd0;
            kem_cnt          <= 13'd0;
            kem_in_limit     <= 13'd0;
            kem_rng_limit    <= 13'd0;
            kem_seen_done    <= 1'b0;
            kem_seen_err     <= 1'b0;
            kem_hdr_sent     <= 1'b0;
            gcm_start        <= 1'b0;
            gcm_mode_dec     <= 1'b0;
            gcm_has_aad      <= 1'b0;
            gcm_has_data     <= 1'b0;
            gcm_iv           <= 96'd0;
            gcm_exp_tag      <= 128'd0;
            gcm_hdr_cnt      <= 6'd0;
            aad_rem          <= 16'd0;
            data_rem         <= 16'd0;
            blk_idx          <= 4'd0;
            cur_blk_bytes    <= 5'd0;
            out_tx_idx       <= 5'd0;
            out_tx_len       <= 5'd0;
            blk_buf          <= 128'd0;
            out_buf          <= 128'd0;
            tag_cap          <= 128'd0;
            blk_keep         <= 16'd0;
            cur_blk_last     <= 1'b0;
            s_axis_tdata     <= 128'd0;
            s_axis_tkeep     <= 16'd0;
            s_axis_tlast     <= 1'b0;
            s_axis_tuser     <= 1'b0;
            s_axis_tvalid    <= 1'b0;
            m_axis_tready    <= 1'b0;
            gcm_seen_done    <= 1'b0;
            gcm_auth_ok_cap  <= 1'b0;
            gcm_auth_fail_cap<= 1'b0;
            tr_idx           <= 5'd0;
            last_auth_ok     <= 1'b0;
            last_auth_fail   <= 1'b0;
            last_kem_err     <= 1'b0;
            hb_cnt           <= 26'd0;
        end else begin
            hb_cnt       <= hb_cnt + 26'd1;
            tx_start     <= 1'b0;
            sys_zeroize  <= 1'b0;
            kem_start    <= 1'b0;
            kem_abort    <= 1'b0;
            gcm_start    <= 1'b0;
            m_axis_tready<= 1'b0;

            // Capture asynchronous-to-FSM single-cycle completion pulses
            if (kem_done) begin
                kem_seen_done <= 1'b1;
                kem_seen_err  <= kem_error;
                if (kem_error) last_kem_err <= 1'b1;
            end
            if (gcm_tag_valid) begin
                tag_cap <= gcm_tag_out;
            end
            if (gcm_done) begin
                gcm_seen_done     <= 1'b1;
                gcm_auth_ok_cap   <= gcm_auth_ok;
                gcm_auth_fail_cap <= gcm_auth_fail;
                if (gcm_mode_dec) begin
                    last_auth_ok   <= gcm_auth_ok;
                    last_auth_fail <= gcm_auth_fail;
                end
            end

            // Hardware panic wipe button overrides everything immediately
            if (panic_zeroize) begin
                sys_zeroize      <= 1'b1;
                s_axis_tvalid    <= 1'b0;
                blk_buf          <= 128'd0;
                out_buf          <= 128'd0;
                tag_cap          <= 128'd0;
                gcm_iv           <= 96'd0;
                gcm_exp_tag      <= 128'd0;
                last_auth_ok     <= 1'b0;
                last_auth_fail   <= 1'b0;
                last_kem_err     <= 1'b0;
                cur_cmd          <= 8'h30;
                state            <= S_ZEROIZE_WAIT;
                next_after_hdr   <= S_IDLE;
            end else case (state)
                // Wait for SOF byte 0xA5
                S_IDLE: begin
                    if (rx_avail && rx_head == 8'hA5) begin
                        state <= S_CMD;
                    end
                end

                // Decode command byte
                S_CMD: if (rx_avail) begin
                    cur_cmd <= rx_head;
                    hdr_idx <= 2'd0;
                    case (rx_head)
                        8'h01: begin // PING / STATUS
                            resp_status    <= status_byte;
                            next_after_hdr <= S_IDLE;
                            state          <= S_TX_HDR;
                        end
                        8'h10: begin // KEM_KEYGEN: 0 ext, 64 RNG
                            kem_operation <= 2'd0;
                            kem_in_limit  <= 13'd0;
                            kem_rng_limit <= 13'd64;
                            kem_cnt       <= 13'd0;
                            kem_seen_done <= 1'b0;
                            kem_seen_err  <= 1'b0;
                            kem_hdr_sent  <= 1'b0;
                            last_kem_err  <= 1'b0;
                            state         <= S_KEM_LAUNCH;
                        end
                        8'h11: begin // KEM_ENCAPS: 1568 ext ek, 32 RNG m
                            kem_operation <= 2'd1;
                            kem_in_limit  <= 13'd1568;
                            kem_rng_limit <= 13'd1600;
                            kem_cnt       <= 13'd0;
                            kem_seen_done <= 1'b0;
                            kem_seen_err  <= 1'b0;
                            kem_hdr_sent  <= 1'b0;
                            last_kem_err  <= 1'b0;
                            state         <= S_KEM_LAUNCH;
                        end
                        8'h12: begin // KEM_DECAPS: 4736 ext (dk||ct), 0 RNG
                            kem_operation <= 2'd2;
                            kem_in_limit  <= 13'd4736;
                            kem_rng_limit <= 13'd4736;
                            kem_cnt       <= 13'd0;
                            kem_seen_done <= 1'b0;
                            kem_seen_err  <= 1'b0;
                            kem_hdr_sent  <= 1'b0;
                            last_kem_err  <= 1'b0;
                            state         <= S_KEM_LAUNCH;
                        end
                        8'h20, 8'h21: begin // GCM_ENCRYPT / GCM_DECRYPT
                            gcm_mode_dec      <= (rx_head == 8'h21);
                            gcm_hdr_cnt       <= 6'd0;
                            gcm_seen_done     <= 1'b0;
                            gcm_auth_ok_cap   <= 1'b0;
                            gcm_auth_fail_cap <= 1'b0;
                            tag_cap           <= 128'd0;
                            state             <= S_GCM_HDR;
                        end
                        8'h30: begin // SYS_ZEROIZE
                            sys_zeroize    <= 1'b1;
                            blk_buf        <= 128'd0;
                            out_buf        <= 128'd0;
                            tag_cap        <= 128'd0;
                            gcm_iv         <= 96'd0;
                            gcm_exp_tag    <= 128'd0;
                            last_auth_ok   <= 1'b0;
                            last_auth_fail <= 1'b0;
                            last_kem_err   <= 1'b0;
                            next_after_hdr <= S_TX_HDR; // send ACK after zeroize completes
                            resp_status    <= 8'h00;
                            state          <= S_ZEROIZE_WAIT;
                        end
                        default: begin
                            resp_status    <= 8'hFE; // unknown command
                            next_after_hdr <= S_IDLE;
                            state          <= S_TX_HDR;
                        end
                    endcase
                end

                // Send 3-byte response header [0x5A, cur_cmd, resp_status]
                S_TX_HDR: begin
                    if (tx_can_send) begin
                        tx_start <= 1'b1;
                        case (hdr_idx)
                            2'd0: begin tx_data <= 8'h5A;       hdr_idx <= 2'd1; end
                            2'd1: begin tx_data <= cur_cmd;     hdr_idx <= 2'd2; end
                            default: begin
                                tx_data <= resp_status;
                                hdr_idx <= 2'd0;
                                state   <= next_after_hdr;
                            end
                        endcase
                    end
                end

                // Launch ML-KEM-1024 when ready
                S_KEM_LAUNCH: begin
                    if (kem_start_ready) begin
                        kem_start <= 1'b1;
                        state     <= S_KEM_FEED;
                    end
                end

                // Stream input bytes from RX FIFO into kem_in_* and/or rng_*
                S_KEM_FEED: begin
                    if (kem_seen_done) begin
                        // Early fault (e.g. watchdog or framing error)
                        resp_status    <= {4'hE, 1'b0, kem_entropy_fault, kem_timeout_fault, kem_seen_err};
                        hdr_idx        <= 2'd0;
                        next_after_hdr <= S_IDLE;
                        state          <= S_TX_HDR;
                    end else if (kem_cnt == kem_rng_limit) begin
                        state <= S_KEM_WAIT_OUT;
                    end else if (rx_pop) begin
                        kem_cnt <= kem_cnt + 13'd1;
                    end
                end

                // Wait for KEM compute to produce first external output or complete (Decaps / error)
                S_KEM_WAIT_OUT: begin
                    if (kem_seen_done) begin
                        resp_status    <= kem_seen_err ? 8'hE1 :
                                          ((kem_operation == 2'd2 && !gcm_key_loaded) ? 8'hE2 : 8'h00);
                        hdr_idx        <= 2'd0;
                        next_after_hdr <= S_IDLE;
                        state          <= S_TX_HDR;
                    end else if (pub_out_valid || dk_out_valid) begin
                        resp_status    <= 8'h00;
                        hdr_idx        <= 2'd0;
                        kem_hdr_sent   <= 1'b1;
                        next_after_hdr <= S_KEM_DRAIN;
                        state          <= S_TX_HDR;
                    end
                end

                // Stream pub_out (ek or ct) and dk_out (dk on KeyGen only) directly to UART TX
                S_KEM_DRAIN: begin
                    if (pub_out_valid && pub_out_ready) begin
                        tx_start <= 1'b1;
                        tx_data  <= pub_out_data;
                        if (pub_out_last && kem_operation == 2'd1) begin
                            state <= S_KEM_WAIT_END;
                        end
                    end else if (dk_out_valid && dk_out_ready) begin
                        tx_start <= 1'b1;
                        tx_data  <= dk_out_data;
                        if (dk_out_last) begin
                            state <= S_KEM_WAIT_END;
                        end
                    end else if (kem_seen_done) begin
                        state <= S_IDLE;
                    end
                end

                // Wait for post-drain parallel BRAM wipe & kem_done, then send 1B final status
                S_KEM_WAIT_END: begin
                    if (kem_seen_done && tx_can_send) begin
                        tx_start <= 1'b1;
                        tx_data  <= kem_seen_err ? 8'hE1 :
                                    ((kem_operation == 2'd1 && !gcm_key_loaded) ? 8'hE2 : 8'h00);
                        state    <= S_IDLE;
                    end
                end

                // Parse AES-256-GCM header: 12B IV + 2B aad_len + 2B data_len (+ 16B exp_tag if dec)
                S_GCM_HDR: if (rx_avail) begin
                    if (gcm_hdr_cnt < 6'd12) begin
                        gcm_iv <= {gcm_iv[87:0], rx_head};
                    end else if (gcm_hdr_cnt == 6'd12) begin
                        aad_rem[15:8] <= rx_head;
                    end else if (gcm_hdr_cnt == 6'd13) begin
                        aad_rem[7:0] <= rx_head;
                    end else if (gcm_hdr_cnt == 6'd14) begin
                        data_rem[15:8] <= rx_head;
                    end else if (gcm_hdr_cnt == 6'd15) begin
                        data_rem[7:0] <= rx_head;
                    end else begin
                        gcm_exp_tag <= {gcm_exp_tag[119:0], rx_head};
                    end

                    if ((gcm_mode_dec && gcm_hdr_cnt == 6'd31) ||
                        (!gcm_mode_dec && gcm_hdr_cnt == 6'd15)) begin
                        if (!gcm_key_loaded) begin
                            resp_status    <= 8'hFF; // ERR_NO_KEY
                            hdr_idx        <= 2'd0;
                            next_after_hdr <= S_IDLE;
                            state          <= S_TX_HDR;
                        end else begin
                            state <= S_GCM_START;
                        end
                    end else begin
                        gcm_hdr_cnt <= gcm_hdr_cnt + 6'd1;
                    end
                end

                // Start AES-256-GCM engine & transmit 3-byte ACK header
                S_GCM_START: begin
                    if (gcm_ready) begin
                        gcm_has_aad    <= (aad_rem != 16'd0);
                        gcm_has_data   <= (data_rem != 16'd0);
                        gcm_start      <= 1'b1;
                        blk_idx        <= 4'd0;
                        blk_buf        <= 128'd0;
                        blk_keep       <= 16'd0;
                        resp_status    <= 8'h00;
                        hdr_idx        <= 2'd0;
                        next_after_hdr <= (aad_rem != 16'd0)  ? S_GCM_AAD_RX :
                                          (data_rem != 16'd0) ? S_GCM_DAT_RX : S_GCM_WAIT_FIN;
                        state          <= S_TX_HDR;
                    end
                end

                // Pack AAD bytes MSB-first into 128-bit AXI-Stream beats
                S_GCM_AAD_RX: if (rx_avail) begin
                    blk_buf[(15 - blk_idx) * 8 +: 8] <= rx_head;
                    blk_keep[15 - blk_idx]           <= 1'b1;
                    aad_rem                          <= aad_rem - 16'd1;
                    if (blk_idx == 4'd15 || aad_rem == 16'd1) begin
                        cur_blk_last <= (aad_rem == 16'd1);
                        state        <= S_GCM_AAD_PUSH;
                    end else begin
                        blk_idx <= blk_idx + 4'd1;
                    end
                end

                S_GCM_AAD_PUSH: begin
                    if (!s_axis_tvalid) begin
                        s_axis_tdata  <= blk_buf;
                        s_axis_tkeep  <= blk_keep;
                        s_axis_tlast  <= cur_blk_last;
                        s_axis_tuser  <= 1'b1;
                        s_axis_tvalid <= 1'b1;
                    end else if (s_axis_tready) begin
                        s_axis_tvalid <= 1'b0;
                        blk_idx       <= 4'd0;
                        blk_buf       <= 128'd0;
                        blk_keep      <= 16'd0;
                        if (cur_blk_last) begin
                            state <= (data_rem != 16'd0) ? S_GCM_DAT_RX : S_GCM_WAIT_FIN;
                        end else begin
                            state <= S_GCM_AAD_RX;
                        end
                    end
                end

                // Pack payload bytes MSB-first into 128-bit AXI-Stream beats
                S_GCM_DAT_RX: if (rx_avail) begin
                    blk_buf[(15 - blk_idx) * 8 +: 8] <= rx_head;
                    blk_keep[15 - blk_idx]           <= 1'b1;
                    data_rem                         <= data_rem - 16'd1;
                    if (blk_idx == 4'd15 || data_rem == 16'd1) begin
                        cur_blk_bytes <= {1'b0, blk_idx} + 5'd1;
                        cur_blk_last  <= (data_rem == 16'd1);
                        state         <= S_GCM_DAT_PUSH;
                    end else begin
                        blk_idx <= blk_idx + 4'd1;
                    end
                end

                S_GCM_DAT_PUSH: begin
                    if (!s_axis_tvalid) begin
                        s_axis_tdata  <= blk_buf;
                        s_axis_tkeep  <= blk_keep;
                        s_axis_tlast  <= cur_blk_last;
                        s_axis_tuser  <= 1'b0;
                        s_axis_tvalid <= 1'b1;
                    end else if (s_axis_tready) begin
                        s_axis_tvalid <= 1'b0;
                        blk_idx       <= 4'd0;
                        blk_buf       <= 128'd0;
                        blk_keep      <= 16'd0;
                        state         <= S_GCM_DAT_WAIT;
                    end
                end

                // Capture processed 128-bit output block from AES-256-GCM
                S_GCM_DAT_WAIT: begin
                    m_axis_tready <= 1'b1;
                    if (m_axis_tvalid && m_axis_tready) begin
                        m_axis_tready <= 1'b0;
                        out_buf       <= m_axis_tdata;
                        out_tx_len    <= cur_blk_bytes;
                        out_tx_idx    <= 5'd0;
                        state         <= S_GCM_DAT_TX;
                    end
                end

                // Stream output block bytes MSB-first over UART TX
                S_GCM_DAT_TX: begin
                    if (tx_can_send) begin
                        tx_start <= 1'b1;
                        tx_data  <= out_buf[(15 - out_tx_idx[3:0]) * 8 +: 8];
                        if (out_tx_idx + 5'd1 == out_tx_len) begin
                            out_buf <= 128'd0;
                            state   <= cur_blk_last ? S_GCM_WAIT_FIN : S_GCM_DAT_RX;
                        end else begin
                            out_tx_idx <= out_tx_idx + 5'd1;
                        end
                    end
                end

                // Wait for gcm_done (Tag / Auth verification finished)
                S_GCM_WAIT_FIN: begin
                    if (gcm_seen_done) begin
                        tr_idx <= 5'd0;
                        state  <= S_GCM_TRAILER;
                    end
                end

                // Encrypt: send 16B tag; Decrypt: send 1B auth status (0x01=OK, 0x00=FAIL)
                S_GCM_TRAILER: begin
                    if (tx_can_send) begin
                        tx_start <= 1'b1;
                        if (gcm_mode_dec) begin
                            tx_data <= gcm_auth_ok_cap ? 8'h01 : 8'h00;
                            state   <= S_IDLE;
                        end else begin
                            tx_data <= tag_cap[(15 - tr_idx[3:0]) * 8 +: 8];
                            if (tr_idx == 5'd15) state <= S_IDLE;
                            else                 tr_idx <= tr_idx + 5'd1;
                        end
                    end
                end

                // Wait until zeroize scrub completes on both KEM and GCM
                S_ZEROIZE_WAIT: begin
                    if (kem_start_ready && !gcm_key_loaded) begin
                        if (next_after_hdr == S_TX_HDR) begin
                            hdr_idx        <= 2'd0;
                            next_after_hdr <= S_IDLE;
                            state          <= S_TX_HDR;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
