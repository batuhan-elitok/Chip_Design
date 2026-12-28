`timescale 1ns/1ps
`default_nettype none
// Streaming 115,200-baud USB-UART Command Bridge for NIST FIPS 204 ML-DSA-87.
//
// Binary Frame Protocol (Sync = 0xA5):
//   0x01 PING:
//     Host -> FPGA: [0xA5, 0x01]
//     FPGA -> Host: [0xA5, 0x01, 0x00, 0x87]
//
//   0x10 KEYGEN:
//     Host -> FPGA: [0xA5, 0x10] + 32B xi
//     FPGA -> Host: [0xA5, 0x10, 0x00] + 2592B pk + 4896B sk
//
//   0x11 SIGN:
//     Host -> FPGA: [0xA5, 0x11, flags, ctx_len, msg_len_lo, msg_len_hi]
//                   + (if !flags[1]: 32B rnd) + 4896B sk + ctx + msg
//                   flags[0]=pure_mode (1=Pure, 0=Internal), flags[1]=deterministic (1=rnd=0)
//     FPGA -> Host: [0xA5, 0x11, 0x00] + 4627B sig
//
//   0x12 VERIFY:
//     Host -> FPGA: [0xA5, 0x12, flags, ctx_len, msg_len_lo, msg_len_hi]
//                   + 2592B pk + 4627B sig + ctx + msg
//     FPGA -> Host: [0xA5, 0x12, status]   (status: 0x00 = VALID, 0x01 = INVALID)
//
//   0x30 ZEROIZE:
//     Host -> FPGA: [0xA5, 0x30]
//     FPGA -> Host: [0xA5, 0x30, 0x00]     (after full 8192-cycle parallel BRAM + Keccak wipe)
module mldsa87_uart_top #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        panic_zeroize,
    input  wire        ext_rng_fault,
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire [15:0] status_leds
);
    localparam [7:0] SYNC_BYTE   = 8'hA5;
    localparam [7:0] CMD_PING    = 8'h01;
    localparam [7:0] CMD_KEYGEN  = 8'h10;
    localparam [7:0] CMD_SIGN    = 8'h11;
    localparam [7:0] CMD_VERIFY  = 8'h12;
    localparam [7:0] CMD_ZEROIZE = 8'h30;

    localparam [3:0]
        ST_WAIT_SYNC  = 4'd0,
        ST_WAIT_CMD   = 4'd1,
        ST_HDR_FLAGS  = 4'd2,
        ST_HDR_CTXLEN = 4'd3,
        ST_HDR_MSGLO  = 4'd4,
        ST_HDR_MSGHI  = 4'd5,
        ST_START_CORE = 4'd6,
        ST_FEED_CORE  = 4'd7,
        ST_WAIT_RESP  = 4'd8,
        ST_TX_HDR0    = 4'd9,
        ST_TX_HDR1    = 4'd10,
        ST_TX_HDR2    = 4'd11,
        ST_TX_HDR3    = 4'd12,
        ST_TX_STREAM  = 4'd13,
        ST_WAIT_DONE  = 4'd14;

    // UART PHY
    wire [7:0] rx_byte;
    wire       rx_valid;
    reg        tx_start;
    reg  [7:0] tx_data;
    wire       tx_busy;

    mldsa_uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
        .clk(clk), .rst_n(rst_n), .rx(uart_rx), .rx_data(rx_byte), .rx_valid(rx_valid)
    );
    mldsa_uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
        .clk(clk), .rst_n(rst_n), .tx_start(tx_start), .tx_data(tx_data), .tx(uart_tx), .tx_busy(tx_busy)
    );

    // 64-byte RX ring FIFO
    reg [7:0] fifo_mem [0:63];
    reg [5:0] fifo_wr, fifo_rd;
    reg [6:0] fifo_cnt;
    reg       rx_ovf;

    wire       fifo_empty = (fifo_cnt == 7'd0);
    wire       fifo_full  = (fifo_cnt == 7'd64);
    wire [7:0] fifo_head  = fifo_mem[fifo_rd];
    reg        fifo_pop;

    always @(posedge clk) begin
        if (!rst_n) begin
            fifo_wr  <= 6'd0;
            fifo_rd  <= 6'd0;
            fifo_cnt <= 7'd0;
            rx_ovf   <= 1'b0;
        end else begin
            if (panic_zeroize) begin
                fifo_wr  <= 6'd0;
                fifo_rd  <= 6'd0;
                fifo_cnt <= 7'd0;
                rx_ovf   <= 1'b0;
            end else begin
                if (rx_valid && !fifo_full) begin
                    fifo_mem[fifo_wr] <= rx_byte;
                    fifo_wr           <= fifo_wr + 6'd1;
                end else if (rx_valid && fifo_full) begin
                    rx_ovf <= 1'b1;
                end

                if (fifo_pop && !fifo_empty)
                    fifo_rd <= fifo_rd + 6'd1;

                case ({(rx_valid && !fifo_full), (fifo_pop && !fifo_empty)})
                    2'b10: fifo_cnt <= fifo_cnt + 7'd1;
                    2'b01: fifo_cnt <= fifo_cnt - 7'd1;
                    default: ;
                endcase
            end
        end
    end

    // ML-DSA-87 Secure Wrapper (Production mode: TEST_DETERMINISTIC = 0)
    // Entropy bytes (32B xi for KeyGen, 32B rnd for Hedged Sign) are routed strictly
    // into the dedicated rng_* port; host payload (sk/pk/sig/ctx/msg) uses in_*.
    reg        w_start;
    reg [1:0]  w_op;
    reg        w_pure, w_det;
    reg [7:0]  w_ctx_len;
    reg [12:0] w_msg_len;
    reg        w_zero_req;

    wire       w_busy, w_done, w_vok, w_zeroized, w_fault;
    wire       w_rng_ready;
    wire       w_in_ready;
    wire       w_pub_valid, w_sec_valid;
    wire [7:0] w_pub_data, w_sec_data;
    wire       w_any_out_valid = w_pub_valid || w_sec_valid;
    wire [7:0] w_any_out_data  = w_sec_valid ? w_sec_data : w_pub_data;
    reg        w_out_ready;

    reg [3:0]  state;
    wire       feed_active = (state == ST_FEED_CORE) && !fifo_empty;

    mldsa87_secure_wrapper #(.TEST_DETERMINISTIC(0)) u_mldsa (
        .clk                (clk),
        .rst_n              (rst_n),
        .start              (w_start),
        .op                 (w_op),
        .pure_mode          (w_pure),
        .sign_deterministic (w_det),
        .ctx_len            (w_ctx_len),
        .msg_len            (w_msg_len),
        .zeroize_req        (w_zero_req),
        .busy               (w_busy),
        .done               (w_done),
        .verify_ok          (w_vok),
        .zeroized           (w_zeroized),
        .fault_latched      (w_fault),
        .rng_valid          (feed_active),
        .rng_data           (fifo_head),
        .rng_ready          (w_rng_ready),
        .rng_fault          (ext_rng_fault),
        .in_valid           (feed_active),
        .in_data            (fifo_head),
        .in_ready           (w_in_ready),
        .pub_out_valid      (w_pub_valid),
        .pub_out_data       (w_pub_data),
        .pub_out_ready      (w_out_ready && w_pub_valid),
        .sec_out_valid      (w_sec_valid),
        .sec_out_data       (w_sec_data),
        .sec_out_ready      (w_out_ready && w_sec_valid)
    );

    reg [7:0]  cmd_r;
    reg [7:0]  resp_status;
    reg [13:0] in_left;
    reg [13:0] out_left;
    reg        last_vok, last_vfail;
    reg [25:0] hb_cnt;

    wire [13:0] sign_in_total = (w_det ? 14'd4896 : 14'd4928) + {6'd0, w_ctx_len} + {1'b0, w_msg_len};
    wire [13:0] ver_in_total  = 14'd7219 + {6'd0, w_ctx_len} + {1'b0, w_msg_len};

    // Combinational FIFO pop & core out_ready
    always @(*) begin
        fifo_pop    = 1'b0;
        w_out_ready = 1'b0;
        if (state == ST_WAIT_SYNC || state == ST_WAIT_CMD ||
            state == ST_HDR_FLAGS || state == ST_HDR_CTXLEN ||
            state == ST_HDR_MSGLO || state == ST_HDR_MSGHI) begin
            fifo_pop = !fifo_empty;
        end else if (state == ST_FEED_CORE) begin
            fifo_pop = !fifo_empty && (w_in_ready || w_rng_ready);
        end else if (state == ST_TX_STREAM) begin
            w_out_ready = w_any_out_valid && !tx_busy && !tx_start;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= ST_WAIT_SYNC;
            cmd_r       <= 8'd0;
            resp_status <= 8'd0;
            w_start     <= 1'b0;
            w_op        <= 2'd0;
            w_pure      <= 1'b1;
            w_det       <= 1'b1;
            w_ctx_len   <= 8'd0;
            w_msg_len   <= 13'd0;
            w_zero_req  <= 1'b0;
            in_left     <= 14'd0;
            out_left    <= 14'd0;
            tx_start    <= 1'b0;
            tx_data     <= 8'd0;
            last_vok    <= 1'b0;
            last_vfail  <= 1'b0;
            hb_cnt      <= 26'd0;
        end else begin
            hb_cnt     <= hb_cnt + 26'd1;
            w_start    <= 1'b0;
            w_zero_req <= 1'b0;
            tx_start   <= 1'b0;

            if (panic_zeroize) begin
                w_zero_req <= 1'b1;
                last_vok   <= 1'b0;
                last_vfail <= 1'b0;
                if (!w_busy) begin
                    w_op    <= 2'd3; // OP_ZEROIZE
                    w_start <= 1'b1;
                end
                state <= ST_WAIT_DONE;
            end else case (state)
                ST_WAIT_SYNC: if (!fifo_empty) begin
                    if (fifo_head == SYNC_BYTE)
                        state <= ST_WAIT_CMD;
                end

                ST_WAIT_CMD: if (!fifo_empty) begin
                    cmd_r <= fifo_head;
                    case (fifo_head)
                        CMD_PING: begin
                            resp_status <= 8'h00;
                            out_left    <= 14'd0;
                            state       <= ST_TX_HDR0;
                        end
                        CMD_KEYGEN: begin
                            w_op      <= 2'd0;
                            w_pure    <= 1'b1;
                            w_det     <= 1'b0;
                            w_ctx_len <= 8'd0;
                            w_msg_len <= 13'd0;
                            in_left   <= 14'd32;
                            out_left  <= 14'd7488; // 2592B pk + 4896B sk
                            state     <= ST_START_CORE;
                        end
                        CMD_SIGN: begin
                            w_op     <= 2'd1;
                            out_left <= 14'd4627;
                            state    <= ST_HDR_FLAGS;
                        end
                        CMD_VERIFY: begin
                            w_op     <= 2'd2;
                            out_left <= 14'd0;
                            state    <= ST_HDR_FLAGS;
                        end
                        CMD_ZEROIZE: begin
                            w_op        <= 2'd3;
                            resp_status <= 8'h00;
                            in_left     <= 14'd0;
                            out_left    <= 14'd0;
                            state       <= ST_START_CORE;
                        end
                        default: begin
                            state <= ST_WAIT_SYNC;
                        end
                    endcase
                end

                ST_HDR_FLAGS: if (!fifo_empty) begin
                    w_pure <= fifo_head[0];
                    w_det  <= fifo_head[1];
                    state  <= ST_HDR_CTXLEN;
                end

                ST_HDR_CTXLEN: if (!fifo_empty) begin
                    w_ctx_len <= fifo_head;
                    state     <= ST_HDR_MSGLO;
                end

                ST_HDR_MSGLO: if (!fifo_empty) begin
                    w_msg_len[7:0] <= fifo_head;
                    state          <= ST_HDR_MSGHI;
                end

                ST_HDR_MSGHI: if (!fifo_empty) begin
                    w_msg_len[12:8] <= fifo_head[4:0];
                    state           <= ST_START_CORE;
                end

                ST_START_CORE: begin
                    w_start <= 1'b1;
                    if (cmd_r == CMD_SIGN) begin
                        in_left <= sign_in_total;
                        state   <= ST_FEED_CORE;
                    end else if (cmd_r == CMD_VERIFY) begin
                        in_left <= ver_in_total;
                        state   <= ST_FEED_CORE;
                    end else if (cmd_r == CMD_KEYGEN) begin
                        state   <= ST_FEED_CORE;
                    end else begin
                        state   <= ST_WAIT_RESP;
                    end
                end

                ST_FEED_CORE: begin
                    if (w_fault) begin
                        in_left  <= 14'd0;
                        out_left <= 14'd0;
                        state    <= ST_WAIT_RESP;
                    end else if (!fifo_empty && (w_in_ready || w_rng_ready)) begin
                        if (in_left == 14'd1) begin
                            in_left <= 14'd0;
                            state   <= ST_WAIT_RESP;
                        end else begin
                            in_left <= in_left - 14'd1;
                        end
                    end
                end

                ST_WAIT_RESP: begin
                    if (w_done && w_fault) begin
                        resp_status <= 8'hE1; // Entropy / wrapper fault latched + zeroized
                        out_left    <= 14'd0;
                        state       <= ST_TX_HDR0;
                    end else if (cmd_r == CMD_KEYGEN || cmd_r == CMD_SIGN) begin
                        if (w_any_out_valid) begin
                            resp_status <= 8'h00;
                            state       <= ST_TX_HDR0;
                        end
                    end else if (w_done) begin
                        if (cmd_r == CMD_VERIFY) begin
                            resp_status <= w_vok ? 8'h00 : 8'h01;
                            last_vok    <= w_vok;
                            last_vfail  <= ~w_vok;
                        end else begin
                            resp_status <= 8'h00;
                            last_vok    <= 1'b0;
                            last_vfail  <= 1'b0;
                        end
                        state <= ST_TX_HDR0;
                    end
                end

                ST_TX_HDR0: if (!tx_busy && !tx_start) begin
                    tx_data  <= SYNC_BYTE;
                    tx_start <= 1'b1;
                    state    <= ST_TX_HDR1;
                end

                ST_TX_HDR1: if (!tx_busy && !tx_start) begin
                    tx_data  <= cmd_r;
                    tx_start <= 1'b1;
                    state    <= ST_TX_HDR2;
                end

                ST_TX_HDR2: if (!tx_busy && !tx_start) begin
                    tx_data  <= resp_status;
                    tx_start <= 1'b1;
                    if (cmd_r == CMD_PING)
                        state <= ST_TX_HDR3;
                    else if (out_left != 14'd0)
                        state <= ST_TX_STREAM;
                    else
                        state <= ST_WAIT_SYNC;
                end

                ST_TX_HDR3: if (!tx_busy && !tx_start) begin
                    tx_data  <= 8'h87; // ML-DSA-87 identifier
                    tx_start <= 1'b1;
                    state    <= ST_WAIT_SYNC;
                end

                ST_TX_STREAM: begin
                    if (w_any_out_valid && !tx_busy && !tx_start) begin
                        tx_data  <= w_any_out_data;
                        tx_start <= 1'b1;
                        if (out_left == 14'd1) begin
                            out_left <= 14'd0;
                            state    <= ST_WAIT_DONE;
                        end else begin
                            out_left <= out_left - 14'd1;
                        end
                    end
                end

                ST_WAIT_DONE: begin
                    if (!w_busy && !tx_busy && !tx_start)
                        state <= ST_WAIT_SYNC;
                end

                default: state <= ST_WAIT_SYNC;
            endcase
        end
    end

    assign status_leds[0]     = hb_cnt[25];
    assign status_leds[1]     = ~w_busy;
    assign status_leds[2]     = w_busy;
    assign status_leds[3]     = w_zeroized;
    assign status_leds[4]     = last_vok;
    assign status_leds[5]     = last_vfail;
    assign status_leds[6]     = w_fault | rx_ovf;
    assign status_leds[7]     = ~fifo_empty;
    assign status_leds[11:8]  = state;
    assign status_leds[15:12] = cmd_r[3:0];
endmodule
`default_nettype wire
