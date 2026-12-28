`timescale 1ns/1ps
`default_nettype none
module tb_mldsa87_uart;
    localparam integer CLKS_PER_BIT = 4;
    localparam integer BIT_NS       = CLKS_PER_BIT * 10;
    localparam integer PK_LEN       = 2592;
    localparam integer SK_LEN       = 4896;
    localparam integer SIG_LEN      = 4627;
    localparam integer MSG_P_LEN    = 41;
    localparam integer CTX_P_LEN    = 9;

    reg         clk  = 1'b0;
    reg         btnC = 1'b1; // active-high reset
    reg         btnU = 1'b0; // active-high panic zeroize
    reg         RsRx = 1'b1;
    wire        RsTx;
    wire [15:0] led;

    always #5 clk = ~clk;

    mldsa87_basys3_top #(
        .CLKS_PER_BIT(CLKS_PER_BIT)
    ) dut (
        .clk  (clk),
        .btnC (btnC),
        .btnU (btnU),
        .RsRx (RsRx),
        .RsTx (RsTx),
        .led  (led)
    );

    reg [7:0] v_seed [0:31];
    reg [7:0] v_hrnd [0:31];
    reg [7:0] v_pk   [0:PK_LEN-1];
    reg [7:0] v_sk   [0:SK_LEN-1];
    reg [7:0] v_mp   [0:MSG_P_LEN-1];
    reg [7:0] v_cp   [0:CTX_P_LEN-1];
    reg [7:0] v_sp   [0:SIG_LEN-1];
    reg [7:0] v_sh   [0:SIG_LEN-1];

    integer i;
    reg [7:0] rx_b;

    task uart_send;
        input [7:0] data;
        integer b;
        begin
            RsRx = 1'b0; // start bit
            #(BIT_NS);
            for (b = 0; b < 8; b = b + 1) begin
                RsRx = data[b];
                #(BIT_NS);
            end
            RsRx = 1'b1; // stop bit
            #(BIT_NS);
        end
    endtask

    task uart_recv;
        output [7:0] data;
        integer b;
        reg [7:0] tmp;
        begin
            @(negedge RsTx);
            #(BIT_NS + (BIT_NS / 2));
            for (b = 0; b < 8; b = b + 1) begin
                tmp[b] = RsTx;
                #(BIT_NS);
            end
            data = tmp;
        end
    endtask

    task expect_byte;
        input [7:0]   exp;
        input [255:0] tag;
        begin
            uart_recv(rx_b);
            if (rx_b !== exp) begin
                $display("FAIL tb_mldsa87_uart (%0s): got=%02x exp=%02x", tag, rx_b, exp);
                $fatal(1);
            end
        end
    endtask

    initial begin
        $readmemh("tb/vectors/e2e_seed.hex",       v_seed);
        $readmemh("tb/vectors/e2e_hedged_rnd.hex", v_hrnd);
        $readmemh("tb/vectors/e2e_pk.hex",         v_pk);
        $readmemh("tb/vectors/e2e_sk.hex",         v_sk);
        $readmemh("tb/vectors/e2e_msg_pure.hex",   v_mp);
        $readmemh("tb/vectors/e2e_ctx_pure.hex",   v_cp);
        $readmemh("tb/vectors/e2e_sig_pure.hex",   v_sp);
        $readmemh("tb/vectors/e2e_sig_hedged.hex", v_sh);

        repeat (10) @(posedge clk);
        btnC = 1'b0;
        repeat (10) @(posedge clk);

        // 1. PING -> [0xA5, 0x01, 0x00, 0x87]
        uart_send(8'hA5);
        uart_send(8'h01);
        expect_byte(8'hA5, "PING sync");
        expect_byte(8'h01, "PING cmd");
        expect_byte(8'h00, "PING status");
        expect_byte(8'h87, "PING dev_id");
        $display("  [1/6] UART PING    PASS (ID=0x87)");

        // 2. KEYGEN -> pk(2592B) + sk(4896B) byte-exact
        uart_send(8'hA5);
        uart_send(8'h10);
        for (i = 0; i < 32; i = i + 1) uart_send(v_seed[i]);

        expect_byte(8'hA5, "KG sync");
        expect_byte(8'h10, "KG cmd");
        expect_byte(8'h00, "KG status");
        for (i = 0; i < PK_LEN; i = i + 1) begin
            uart_recv(rx_b);
            if (rx_b !== v_pk[i]) begin
                $display("FAIL UART KeyGen pk[%0d]: got=%02x exp=%02x", i, rx_b, v_pk[i]);
                $fatal(1);
            end
        end
        for (i = 0; i < SK_LEN; i = i + 1) begin
            uart_recv(rx_b);
            if (rx_b !== v_sk[i]) begin
                $display("FAIL UART KeyGen sk[%0d]: got=%02x exp=%02x", i, rx_b, v_sk[i]);
                $fatal(1);
            end
        end
        // Wait for core auto-zeroize to finish before next command
        while (!led[1]) @(posedge clk);
        $display("  [2/6] UART KEYGEN  PASS (TEST_DETERMINISTIC=0 rng_* -> 2592B pk + 4896B sk)");

        // 3. SIGN (Pure+ctx, Hedged via rng_*: flags = 8'h01)
        uart_send(8'hA5);
        uart_send(8'h11);
        uart_send(8'h01);            // pure=1, det=0 (hedged 32B rnd via rng_*)
        uart_send(CTX_P_LEN[7:0]);
        uart_send(MSG_P_LEN[7:0]);
        uart_send(8'h00);
        for (i = 0; i < 32; i = i + 1)        uart_send(v_hrnd[i]);
        for (i = 0; i < SK_LEN; i = i + 1)    uart_send(v_sk[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) uart_send(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) uart_send(v_mp[i]);

        expect_byte(8'hA5, "HSIGN sync");
        expect_byte(8'h11, "HSIGN cmd");
        expect_byte(8'h00, "HSIGN status");
        for (i = 0; i < SIG_LEN; i = i + 1) begin
            uart_recv(rx_b);
            if (rx_b !== v_sh[i]) begin
                $display("FAIL UART Hedged Sign sig[%0d]: got=%02x exp=%02x", i, rx_b, v_sh[i]);
                $fatal(1);
            end
        end
        while (!led[1]) @(posedge clk);
        $display("  [3/6] UART HSIGN   PASS (4627B hedged sig via rng_* byte-exact)");

        // 4. SIGN (Pure+ctx, deterministic: flags = 8'h03, 0 RNG bytes)
        uart_send(8'hA5);
        uart_send(8'h11);
        uart_send(8'h03);            // pure=1, det=1
        uart_send(CTX_P_LEN[7:0]);
        uart_send(MSG_P_LEN[7:0]);
        uart_send(8'h00);
        for (i = 0; i < SK_LEN; i = i + 1)    uart_send(v_sk[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) uart_send(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) uart_send(v_mp[i]);

        expect_byte(8'hA5, "SIGN sync");
        expect_byte(8'h11, "SIGN cmd");
        expect_byte(8'h00, "SIGN status");
        for (i = 0; i < SIG_LEN; i = i + 1) begin
            uart_recv(rx_b);
            if (rx_b !== v_sp[i]) begin
                $display("FAIL UART Sign sig[%0d]: got=%02x exp=%02x", i, rx_b, v_sp[i]);
                $fatal(1);
            end
        end
        while (!led[1]) @(posedge clk);
        $display("  [4/6] UART DSIGN   PASS (4627B deterministic sig byte-exact vs OpenSSL 3.5.4)");

        // 5. VERIFY (valid -> 0x00, led[4]=1; tampered -> 0x01, led[5]=1)
        uart_send(8'hA5);
        uart_send(8'h12);
        uart_send(8'h01);            // pure=1
        uart_send(CTX_P_LEN[7:0]);
        uart_send(MSG_P_LEN[7:0]);
        uart_send(8'h00);
        for (i = 0; i < PK_LEN; i = i + 1)    uart_send(v_pk[i]);
        for (i = 0; i < SIG_LEN; i = i + 1)   uart_send(v_sp[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) uart_send(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) uart_send(v_mp[i]);

        expect_byte(8'hA5, "VER sync");
        expect_byte(8'h12, "VER cmd");
        expect_byte(8'h00, "VER valid");
        if (!led[4] || led[5]) begin
            $display("FAIL UART Verify valid LEDs: led[4]=%0b led[5]=%0b", led[4], led[5]);
            $fatal(1);
        end

        // Tampered sig byte 0
        uart_send(8'hA5);
        uart_send(8'h12);
        uart_send(8'h01);
        uart_send(CTX_P_LEN[7:0]);
        uart_send(MSG_P_LEN[7:0]);
        uart_send(8'h00);
        for (i = 0; i < PK_LEN; i = i + 1)    uart_send(v_pk[i]);
        for (i = 0; i < SIG_LEN; i = i + 1)   uart_send((i == 0) ? (v_sp[i] ^ 8'h01) : v_sp[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) uart_send(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) uart_send(v_mp[i]);

        expect_byte(8'hA5, "VER_BAD sync");
        expect_byte(8'h12, "VER_BAD cmd");
        expect_byte(8'h01, "VER_BAD status");
        if (led[4] || !led[5]) begin
            $display("FAIL UART Verify tamper LEDs: led[4]=%0b led[5]=%0b", led[4], led[5]);
            $fatal(1);
        end
        $display("  [5/6] UART VERIFY  PASS (valid->0x00/led[4], tamper->0x01/led[5])");

        // 6. CMD_ZEROIZE + Hardware Panic Zeroize (btnU)
        uart_send(8'hA5);
        uart_send(8'h30);
        expect_byte(8'hA5, "ZER sync");
        expect_byte(8'h30, "ZER cmd");
        expect_byte(8'h00, "ZER status");

        repeat (5) @(posedge clk);
        btnU = 1'b1;
        repeat (5) @(posedge clk);
        btnU = 1'b0;
        repeat (10) @(posedge clk);
        while (!led[1]) @(posedge clk);
        if (!led[3] || led[6]) begin
            $display("FAIL Panic zeroize status: led[3]=%0b led[6]=%0b", led[3], led[6]);
            $fatal(1);
        end
        $display("  [6/6] UART ZEROIZE PASS (CMD_ZEROIZE + btnU Hardware Panic Zeroize)");

        $display("PASS tb_mldsa87_uart: Full Basys 3 USB-UART ML-DSA-87 bridge verified!");
        $finish;
    end
endmodule
`default_nettype wire
