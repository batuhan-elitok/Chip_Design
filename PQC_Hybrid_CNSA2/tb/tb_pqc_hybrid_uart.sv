`timescale 1ns/1ps
`default_nettype none
// Bit-accurate serial UART end-to-end testbench for pqc_hybrid_basys3_top.
// Drives RsRx and samples RsTx bit-by-bit (8N1) using the OpenSSL 3.5.4
// verified ML-KEM-1024 + AES-256-GCM golden vector (tb/vectors/hybrid_cnsa2.txt).
module tb_pqc_hybrid_uart;
    localparam integer CLKS_PER_BIT = 8; // fast UART baud for simulation (exact 8N1 framing)

    reg        clk  = 1'b0;
    reg        btnC = 1'b1; // active-high reset button
    reg        btnU = 1'b0; // active-high hardware panic zeroize button
    reg        RsRx = 1'b1; // UART idle high
    wire       RsTx;
    wire [15:0] led;

    always #5 clk = ~clk;

    pqc_hybrid_basys3_top #(
        .IMPL        (1),
        .CLKS_PER_BIT(CLKS_PER_BIT),
        .LOAD_TIMEOUT(65536)
    ) dut (
        .clk (clk),
        .btnC(btnC),
        .btnU(btnU),
        .RsRx(RsRx),
        .RsTx(RsTx),
        .led (led)
    );

    // Golden vector storage loaded from tb/vectors/hybrid_cnsa2.txt
    reg [7:0] v_kg_seed [0:63];
    reg [7:0] v_enc_m   [0:31];
    reg [7:0] v_ek      [0:1567];
    reg [7:0] v_dk      [0:3167];
    reg [7:0] v_ct      [0:1567];
    reg [7:0] v_iv      [0:11];
    reg [7:0] v_tag     [0:15];
    reg [7:0] v_aad     [0:21];
    reg [7:0] v_pt      [0:52];
    reg [7:0] v_gcm_ct  [0:52];

    reg [7:0] cap_ek    [0:1567];
    reg [7:0] cap_dk    [0:3167];
    reg [7:0] cap_ct    [0:1567];
    reg [7:0] cap_gcm   [0:52];
    reg [7:0] cap_tag   [0:15];

    integer i, j, fd, rc, tmp_int, v_naad, v_ndata;
    reg [95:0]  tmp_iv;
    reg [127:0] tmp_tag, tmp_blk, tmp_cblk;
    reg [15:0]  tmp_keep, tmp_ckeep;
    reg [7:0]   rx_b, h0, h1, h2;

    task load_vectors;
        integer idx, bi;
        begin
            fd = $fopen("tb/vectors/hybrid_cnsa2.txt", "r");
            if (!fd) $fatal(1, "Cannot open tb/vectors/hybrid_cnsa2.txt");
            for (i = 0; i < 64;   i = i + 1) begin rc = $fscanf(fd, "%d", tmp_int); v_kg_seed[i] = tmp_int[7:0]; end
            for (i = 0; i < 32;   i = i + 1) begin rc = $fscanf(fd, "%d", tmp_int); v_enc_m[i]   = tmp_int[7:0]; end
            for (i = 0; i < 1568; i = i + 1) begin rc = $fscanf(fd, "%d", tmp_int); v_ek[i]      = tmp_int[7:0]; end
            for (i = 0; i < 3168; i = i + 1) begin rc = $fscanf(fd, "%d", tmp_int); v_dk[i]      = tmp_int[7:0]; end
            for (i = 0; i < 1568; i = i + 1) begin rc = $fscanf(fd, "%d", tmp_int); v_ct[i]      = tmp_int[7:0]; end
            rc = $fscanf(fd, "%h %d %d %h", tmp_iv, v_naad, v_ndata, tmp_tag);
            for (i = 0; i < 12; i = i + 1) v_iv[i]  = tmp_iv[(11 - i)*8 +: 8];
            for (i = 0; i < 16; i = i + 1) v_tag[i] = tmp_tag[(15 - i)*8 +: 8];

            idx = 0;
            for (i = 0; i < v_naad; i = i + 1) begin
                rc = $fscanf(fd, "%h %h", tmp_blk, tmp_keep);
                for (bi = 0; bi < 16; bi = bi + 1) begin
                    if (tmp_keep[15 - bi]) begin
                        v_aad[idx] = tmp_blk[(15 - bi)*8 +: 8];
                        idx = idx + 1;
                    end
                end
            end

            idx = 0;
            for (i = 0; i < v_ndata; i = i + 1) begin
                rc = $fscanf(fd, "%h %h %h", tmp_blk, tmp_cblk, tmp_keep);
                for (bi = 0; bi < 16; bi = bi + 1) begin
                    if (tmp_keep[15 - bi]) begin
                        v_pt[idx]     = tmp_blk[(15 - bi)*8 +: 8];
                        v_gcm_ct[idx] = tmp_cblk[(15 - bi)*8 +: 8];
                        idx = idx + 1;
                    end
                end
            end
            $fclose(fd);
        end
    endtask

    // Bit-bang 1 UART 8N1 byte into RsRx
    task uart_send(input [7:0] b);
        integer bit_i, c;
        begin
            RsRx = 1'b0; // start bit
            for (c = 0; c < CLKS_PER_BIT; c = c + 1) @(posedge clk);
            for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                RsRx = b[bit_i];
                for (c = 0; c < CLKS_PER_BIT; c = c + 1) @(posedge clk);
            end
            RsRx = 1'b1; // stop bit
            for (c = 0; c < CLKS_PER_BIT; c = c + 1) @(posedge clk);
        end
    endtask

    // Receive 1 UART 8N1 byte from RsTx with timeout
    task uart_recv(output [7:0] b);
        integer bit_i, c, wait_cnt;
        begin
            wait_cnt = 0;
            while (RsTx !== 1'b0) begin
                @(posedge clk);
                wait_cnt = wait_cnt + 1;
                if (wait_cnt > 500000) $fatal(1, "UART RX timeout waiting for start bit");
            end
            // Move to mid-start bit
            for (c = 0; c < (CLKS_PER_BIT / 2); c = c + 1) @(posedge clk);
            if (RsTx !== 1'b0) $fatal(1, "UART RX false start bit");
            // Sample 8 data bits LSB-first
            for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                for (c = 0; c < CLKS_PER_BIT; c = c + 1) @(posedge clk);
                b[bit_i] = RsTx;
            end
            // Sample stop bit
            for (c = 0; c < CLKS_PER_BIT; c = c + 1) @(posedge clk);
            if (RsTx !== 1'b1) $fatal(1, "UART RX framing error (stop bit low)");
        end
    endtask

    task recv_hdr(input [7:0] exp_cmd, input [7:0] exp_status);
        begin
            uart_recv(h0); uart_recv(h1); uart_recv(h2);
            if (h0 !== 8'h5A || h1 !== exp_cmd || h2 !== exp_status)
                $fatal(1, "Bad UART resp hdr: got %02x %02x %02x, exp 5a %02x %02x",
                       h0, h1, h2, exp_cmd, exp_status);
        end
    endtask

    // Full-duplex helper: sends GCM data blocks while capturing echoed blocks
    task run_uart_gcm_exchange(input [7:0] cmd_byte, input flip_first_ct);
        integer blk_off, blk_len, k;
        begin
            // Send AAD (22 bytes)
            for (i = 0; i < 22; i = i + 1) uart_send(v_aad[i]);
            // Send Data in 16-byte chunks and read back each chunk (mirrors PC client)
            for (blk_off = 0; blk_off < 53; blk_off = blk_off + 16) begin
                blk_len = ((53 - blk_off) >= 16) ? 16 : (53 - blk_off);
                for (k = 0; k < blk_len; k = k + 1) begin
                    if (cmd_byte == 8'h20)
                        uart_send(v_pt[blk_off + k]);
                    else
                        uart_send((flip_first_ct && (blk_off + k == 0)) ? (cap_gcm[0] ^ 8'h80) : cap_gcm[blk_off + k]);
                end
                for (k = 0; k < blk_len; k = k + 1) begin
                    uart_recv(rx_b);
                    if (cmd_byte == 8'h20) cap_gcm[blk_off + k] = rx_b;
                    else begin
                        if (!flip_first_ct && rx_b !== v_pt[blk_off + k])
                            $fatal(1, "UART GCM decrypt PT mismatch at %0d: got %02x exp %02x",
                                   blk_off + k, rx_b, v_pt[blk_off + k]);
                    end
                end
            end
        end
    endtask

    initial begin
        load_vectors();

        // Release reset and wait for startup BRAM scrub (~8200 cycles)
        repeat (10) @(posedge clk);
        btnC = 1'b0;
        while (!led[1]) @(posedge clk); // led[1] = kem_start_ready
        repeat (20) @(posedge clk);

        // [1/7] PING / STATUS
        uart_send(8'hA5); uart_send(8'h01);
        uart_recv(h0); uart_recv(h1); uart_recv(h2);
        if (h0 !== 8'h5A || h1 !== 8'h01 || h2[0] !== 1'b1 || h2[2] !== 1'b0)
            $fatal(1, "PING failed: %02x %02x %02x", h0, h1, h2);
        $display("PASS [1/7] UART PING/STATUS OK (status=0x%02x, kem_ready=1, key_loaded=0)", h2);

        // [2/7] Party A KEM_KEYGEN over UART
        uart_send(8'hA5); uart_send(8'h10);
        for (i = 0; i < 64; i = i + 1) uart_send(v_kg_seed[i]);
        recv_hdr(8'h10, 8'h00);
        for (i = 0; i < 1568; i = i + 1) begin
            uart_recv(cap_ek[i]);
            if (cap_ek[i] !== v_ek[i]) $fatal(1, "UART KeyGen ek mismatch at %0d", i);
        end
        for (i = 0; i < 3168; i = i + 1) begin
            uart_recv(cap_dk[i]);
            if (cap_dk[i] !== v_dk[i]) $fatal(1, "UART KeyGen dk mismatch at %0d", i);
        end
        uart_recv(rx_b);
        if (rx_b !== 8'h00) $fatal(1, "UART KeyGen final status error: %02x", rx_b);
        if (led[3] !== 1'b0) $fatal(1, "KeyGen must not load GCM key");
        $display("PASS [2/7] UART Party A KEM_KEYGEN (ek=1568B, dk=3168B OpenSSL exact)");

        // [3/7] Party B KEM_ENCAPS over UART (ss stays strictly internal -> loads AES-256-GCM)
        uart_send(8'hA5); uart_send(8'h11);
        for (i = 0; i < 1568; i = i + 1) uart_send(cap_ek[i]);
        for (i = 0; i < 32;   i = i + 1) uart_send(v_enc_m[i]);
        recv_hdr(8'h11, 8'h00);
        for (i = 0; i < 1568; i = i + 1) begin
            uart_recv(cap_ct[i]);
            if (cap_ct[i] !== v_ct[i]) $fatal(1, "UART Encaps ct mismatch at %0d", i);
        end
        uart_recv(rx_b);
        if (rx_b !== 8'h00) $fatal(1, "UART Encaps final status error: %02x", rx_b);
        if (led[3] !== 1'b1) $fatal(1, "Encaps failed to load internal GCM key (led[3]=0)");
        $display("PASS [3/7] UART Party B KEM_ENCAPS (ct=1568B exact, ss strictly internal -> led[3]=1)");

        // [4/7] Party B AES-256-GCM Encrypt over UART (22B AAD + 53B PT)
        uart_send(8'hA5); uart_send(8'h20);
        for (i = 0; i < 12; i = i + 1) uart_send(v_iv[i]);
        uart_send(8'h00); uart_send(8'd22); // aad_len = 22
        uart_send(8'h00); uart_send(8'd53); // pt_len  = 53
        recv_hdr(8'h20, 8'h00);
        run_uart_gcm_exchange(8'h20, 1'b0);
        for (i = 0; i < 16; i = i + 1) begin
            uart_recv(cap_tag[i]);
            if (cap_tag[i] !== v_tag[i]) $fatal(1, "UART GCM Tag mismatch at %0d", i);
        end
        for (i = 0; i < 53; i = i + 1) begin
            if (cap_gcm[i] !== v_gcm_ct[i]) $fatal(1, "UART GCM CT mismatch at %0d", i);
        end
        $display("PASS [4/7] UART Party B AES-256-GCM Encrypt (53B CT + 16B Tag OpenSSL exact)");

        // [5/7] UART SYS_ZEROIZE + verify GCM returns ERR_NO_KEY (0xFF)
        uart_send(8'hA5); uart_send(8'h30);
        recv_hdr(8'h30, 8'h00);
        if (led[3] !== 1'b0) $fatal(1, "SYS_ZEROIZE did not clear gcm_key_loaded");
        uart_send(8'hA5); uart_send(8'h20);
        for (i = 0; i < 12; i = i + 1) uart_send(v_iv[i]);
        uart_send(8'h00); uart_send(8'd0);
        uart_send(8'h00); uart_send(8'd0);
        recv_hdr(8'h20, 8'hFF);
        $display("PASS [5/7] UART SYS_ZEROIZE wiped key (led[3]=0) & unkeyed GCM rejected (0xFF)");

        // [6/7] Party A KEM_DECAPS + AES-256-GCM Decrypt over UART (valid)
        uart_send(8'hA5); uart_send(8'h12);
        for (i = 0; i < 3168; i = i + 1) uart_send(cap_dk[i]);
        for (i = 0; i < 1568; i = i + 1) uart_send(cap_ct[i]);
        recv_hdr(8'h12, 8'h00);
        if (led[3] !== 1'b1) $fatal(1, "Decaps did not load internal GCM key");

        uart_send(8'hA5); uart_send(8'h21);
        for (i = 0; i < 12; i = i + 1) uart_send(v_iv[i]);
        uart_send(8'h00); uart_send(8'd22);
        uart_send(8'h00); uart_send(8'd53);
        for (i = 0; i < 16; i = i + 1) uart_send(cap_tag[i]);
        recv_hdr(8'h21, 8'h00);
        run_uart_gcm_exchange(8'h21, 1'b0);
        uart_recv(rx_b);
        if (rx_b !== 8'h01 || led[5] !== 1'b1 || led[6] !== 1'b0)
            $fatal(1, "UART valid GCM decrypt auth failed (rx=%02x led5=%b led6=%b)", rx_b, led[5], led[6]);
        $display("PASS [6/7] UART Party A KEM_DECAPS + GCM Decrypt (53B PT exact, auth=0x01, led[5]=1)");

        // [7/7] Tamper test (1-bit flipped CT) + Physical btnU Panic Zeroize
        uart_send(8'hA5); uart_send(8'h21);
        for (i = 0; i < 12; i = i + 1) uart_send(v_iv[i]);
        uart_send(8'h00); uart_send(8'd22);
        uart_send(8'h00); uart_send(8'd53);
        for (i = 0; i < 16; i = i + 1) uart_send(cap_tag[i]);
        recv_hdr(8'h21, 8'h00);
        run_uart_gcm_exchange(8'h21, 1'b1);
        uart_recv(rx_b);
        if (rx_b !== 8'h00 || led[6] !== 1'b1)
            $fatal(1, "UART tampered CT not rejected (rx=%02x led6=%b)", rx_b, led[6]);

        // Press physical btnU (Hardware Panic Zeroize)
        repeat (4) @(posedge clk);
        btnU = 1'b1;
        repeat (6) @(posedge clk);
        btnU = 1'b0;
        repeat (10) @(posedge clk);
        if (led[3] !== 1'b0 || led[6] !== 1'b0)
            $fatal(1, "btnU panic zeroize failed (led3=%b led6=%b)", led[3], led[6]);
        $display("PASS [7/7] UART tampered CT rejected (auth=0x00, led[6]=1) & btnU panic zeroize cleared board");

        $display("PASS tb_pqc_hybrid_uart: Full Basys 3 UART CNSA 2.0 demo verified end-to-end");
        $finish;
    end

    initial begin
        #500_000_000;
        $fatal(1, "Global simulation timeout");
    end
endmodule
`default_nettype wire
