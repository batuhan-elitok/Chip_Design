`timescale 1ns/1ps
// End-to-End Post-Quantum CNSA 2.0 Hybrid Testbench (ML-KEM-1024 + AES-256-GCM).
// Verifies full Alice <-> Bob flow on a single hardware instance:
//   1. Party A ML-KEM-1024 KeyGen -> ek (pub_out), dk (dk_out); gcm_key_loaded stays 0
//   2. Party B ML-KEM-1024 Encaps(ek) -> ss_B flows strictly internally into AES-256-GCM
//      (dk_out_valid NEVER asserts), ct exits pub_out
//   3. Party B AES-256-GCM Encrypt(AAD, PT) -> CT + 128-bit Tag matched bit-for-bit vs OpenSSL 3.5.4
//   4. sys_zeroize -> wipes AES-256-GCM key/GHASH/AES state (verified hierarchically)
//   5. Party A ML-KEM-1024 Decaps(dk, ct) -> ss_A flows strictly internally into AES-256-GCM
//   6. Party A AES-256-GCM Decrypt(AAD, CT, Tag) -> PT recovered 100%, auth_ok=1, auth_fail=0
//   7. Tamper Tests:
//      a) Ciphertext 1-bit flip -> auth_fail=1
//      b) Tag 1-bit flip        -> auth_fail=1
//      c) AAD 1-bit flip        -> auth_fail=1
//      d) ML-KEM ct 1-bit flip  -> constant-time implicit rejection ss_bad -> GCM auth_fail=1
module tb_pqc_cnsa2_hybrid;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst_n          = 1'b0;
    reg         sys_zeroize    = 1'b0;
    reg         kem_start      = 1'b0;
    reg         kem_abort      = 1'b0;
    reg [1:0]   kem_operation  = 2'd0;
    wire        kem_start_ready, kem_busy, kem_done, kem_error, kem_tf, kem_ef;

    reg         kem_in_valid   = 1'b0;
    reg [7:0]   kem_in_data    = 8'd0;
    reg         kem_in_last    = 1'b0;
    wire        kem_in_ready;

    reg         rng_valid      = 1'b0;
    reg [7:0]   rng_data       = 8'd0;
    reg         rng_fault      = 1'b0;
    wire        rng_ready;

    wire        pub_out_valid, pub_out_last;
    wire [7:0]  pub_out_data;
    reg         pub_out_ready  = 1'b1;

    wire        dk_out_valid, dk_out_last;
    wire [7:0]  dk_out_data;
    reg         dk_out_ready   = 1'b1;

    reg         gcm_start      = 1'b0;
    reg         gcm_mode_dec   = 1'b0;
    reg         gcm_has_aad    = 1'b0;
    reg         gcm_has_data   = 1'b0;
    reg [95:0]  gcm_iv         = 96'd0;
    reg [127:0] gcm_exp_tag    = 128'd0;
    wire        gcm_ready, gcm_busy, gcm_done, gcm_key_loaded, gcm_key_err;

    reg [127:0] s_tdata        = 128'd0;
    reg [15:0]  s_tkeep        = 16'd0;
    reg         s_tlast        = 1'b0;
    reg         s_tuser        = 1'b0;
    reg         s_tvalid       = 1'b0;
    wire        s_tready;

    wire [127:0] m_tdata;
    wire [15:0]  m_tkeep;
    wire         m_tlast;
    wire         m_tvalid;
    reg          m_tready      = 1'b1;

    wire [127:0] gcm_tag_out;
    wire         gcm_tag_valid, gcm_auth_ok, gcm_auth_fail;

    pqc_cnsa2_hybrid_top #(
        .IMPL              (1),
        .TEST_DETERMINISTIC(0),
        .LOAD_TIMEOUT      (16384)
    ) dut (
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
        .kem_timeout_fault(kem_tf),
        .kem_entropy_fault(kem_ef),
        .kem_in_valid     (kem_in_valid),
        .kem_in_data      (kem_in_data),
        .kem_in_last      (kem_in_last),
        .kem_in_ready     (kem_in_ready),
        .rng_valid        (rng_valid),
        .rng_data         (rng_data),
        .rng_fault        (rng_fault),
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
        .s_axis_tdata     (s_tdata),
        .s_axis_tkeep     (s_tkeep),
        .s_axis_tlast     (s_tlast),
        .s_axis_tuser     (s_tuser),
        .s_axis_tvalid    (s_tvalid),
        .s_axis_tready    (s_tready),
        .m_axis_tdata     (m_tdata),
        .m_axis_tkeep     (m_tkeep),
        .m_axis_tlast     (m_tlast),
        .m_axis_tvalid    (m_tvalid),
        .m_axis_tready    (m_tready),
        .gcm_tag_out      (gcm_tag_out),
        .gcm_tag_valid    (gcm_tag_valid),
        .gcm_auth_ok      (gcm_auth_ok),
        .gcm_auth_fail    (gcm_auth_fail)
    );

    reg [7:0] kg_seed [0:63];
    reg [7:0] enc_m   [0:31];
    reg [7:0] ek_exp  [0:1567];
    reg [7:0] dk_exp  [0:3167];
    reg [7:0] ct_exp  [0:1567];

    reg [7:0] cap_ek  [0:1567];
    reg [7:0] cap_dk  [0:3167];
    reg [7:0] cap_ct  [0:1567];

    reg [95:0]  v_iv;
    reg [127:0] v_tag;
    integer     v_naad, v_ndata;
    reg [127:0] v_aad_d [0:15];
    reg [15:0]  v_aad_k [0:15];
    reg [127:0] v_pt_d  [0:15];
    reg [127:0] v_ct_d  [0:15];
    reg [15:0]  v_dat_k [0:15];

    reg [127:0] tx_ct_cap [0:15];
    reg [127:0] tx_tag_cap;

    task wait_kem_ready;
        integer t;
        begin
            t = 0;
            while (kem_start_ready !== 1'b1) begin
                @(posedge clk); #1;
                t = t + 1;
                if (t > 10000) $fatal(1, "KEM idle timeout");
            end
        end
    endtask

    task run_gcm(
        input         dec,
        input [127:0] tag_in,
        input         flip_aad,
        input         flip_ct,
        input         expect_ok
    );
        integer ai, di, oi, cyc;
        reg [127:0] cur_word;
        reg [127:0] out_buf [0:15];
        begin
            @(negedge clk);
            gcm_mode_dec = dec;
            gcm_has_aad  = (v_naad > 0);
            gcm_has_data = (v_ndata > 0);
            gcm_iv       = v_iv;
            gcm_exp_tag  = tag_in;
            gcm_start    = 1'b1;
            m_tready     = 1'b1;
            #1;
            if (!gcm_ready) $fatal(1, "GCM not ready (key_loaded=%0b)", gcm_key_loaded);
            @(posedge clk); #1;
            @(negedge clk); gcm_start = 1'b0;

            ai = 0; di = 0; oi = 0; cyc = 0;
            while (!gcm_done) begin
                @(negedge clk);
                if (ai < v_naad) begin
                    cur_word = v_aad_d[ai];
                    if (flip_aad && ai == 0) cur_word[120] = ~cur_word[120];
                    s_tdata  = cur_word;
                    s_tkeep  = v_aad_k[ai];
                    s_tlast  = (ai == v_naad - 1);
                    s_tuser  = 1'b1;
                    s_tvalid = 1'b1;
                end else if (di < v_ndata) begin
                    cur_word = dec ? tx_ct_cap[di] : v_pt_d[di];
                    if (flip_ct && dec && di == 0) cur_word[127] = ~cur_word[127];
                    s_tdata  = cur_word;
                    s_tkeep  = v_dat_k[di];
                    s_tlast  = (di == v_ndata - 1);
                    s_tuser  = 1'b0;
                    s_tvalid = 1'b1;
                end else begin
                    s_tvalid = 1'b0;
                    s_tlast  = 1'b0;
                    s_tuser  = 1'b0;
                end

                #1;
                if (s_tvalid && s_tready) begin
                    if (s_tuser) ai = ai + 1;
                    else         di = di + 1;
                end
                if (m_tvalid && m_tready) begin
                    out_buf[oi] = m_tdata;
                    oi = oi + 1;
                end

                @(posedge clk); #1;
                cyc = cyc + 1;
                if (cyc > 20000) $fatal(1, "Hybrid GCM timeout");
            end

            @(negedge clk); s_tvalid = 1'b0;
            if (ai != v_naad || di != v_ndata || oi != v_ndata)
                $fatal(1, "Hybrid GCM beat mismatch");

            if (!dec) begin
                tx_tag_cap = gcm_tag_out;
                if (gcm_tag_out !== v_tag)
                    $fatal(1, "Hybrid GCM Tag mismatch: got=%032h exp=%032h", gcm_tag_out, v_tag);
                for (oi = 0; oi < v_ndata; oi = oi + 1) begin
                    tx_ct_cap[oi] = out_buf[oi];
                    if (out_buf[oi] !== v_ct_d[oi])
                        $fatal(1, "Hybrid GCM CT beat %0d mismatch", oi);
                end
            end else begin
                if (expect_ok) begin
                    if (!gcm_auth_ok || gcm_auth_fail)
                        $fatal(1, "Hybrid valid decrypt rejected! tag=%032h", gcm_tag_out);
                    for (oi = 0; oi < v_ndata; oi = oi + 1) begin
                        if (out_buf[oi] !== v_pt_d[oi])
                            $fatal(1, "Hybrid decrypted PT beat %0d mismatch", oi);
                    end
                end else begin
                    if (gcm_auth_ok || !gcm_auth_fail)
                        $fatal(1, "Hybrid tampered decrypt was NOT rejected!");
                end
            end
        end
    endtask

    integer fd, rc, i, v;

    initial begin
        fd = $fopen("tb/vectors/hybrid_cnsa2.txt", "r");
        if (fd == 0) $fatal(1, "Cannot open tb/vectors/hybrid_cnsa2.txt");
        for (i = 0; i < 64;   i = i + 1) begin rc = $fscanf(fd, "%d", v); kg_seed[i] = v[7:0]; end
        for (i = 0; i < 32;   i = i + 1) begin rc = $fscanf(fd, "%d", v); enc_m[i]   = v[7:0]; end
        for (i = 0; i < 1568; i = i + 1) begin rc = $fscanf(fd, "%d", v); ek_exp[i]  = v[7:0]; end
        for (i = 0; i < 3168; i = i + 1) begin rc = $fscanf(fd, "%d", v); dk_exp[i]  = v[7:0]; end
        for (i = 0; i < 1568; i = i + 1) begin rc = $fscanf(fd, "%d", v); ct_exp[i]  = v[7:0]; end
        rc = $fscanf(fd, "%h %d %d %h", v_iv, v_naad, v_ndata, v_tag);
        if (rc != 4) $fatal(1, "Hybrid GCM header error");
        for (i = 0; i < v_naad; i = i + 1) begin
            rc = $fscanf(fd, "%h %h", v_aad_d[i], v_aad_k[i]);
            if (rc != 2) $fatal(1, "Hybrid AAD parse error");
        end
        for (i = 0; i < v_ndata; i = i + 1) begin
            rc = $fscanf(fd, "%h %h %h", v_pt_d[i], v_ct_d[i], v_dat_k[i]);
            if (rc != 3) $fatal(1, "Hybrid Data parse error");
        end
        $fclose(fd);

        @(negedge clk); rst_n = 1'b0;
        repeat (4) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;
        wait_kem_ready();

        // ---------------------------------------------------------------------
        // STEP 1: Party A — ML-KEM-1024 KeyGen (RNG seed -> pub_out=ek, dk_out=dk)
        // ---------------------------------------------------------------------
        begin : step1_keygen
            integer rs, pg, dg, cyc;
            @(negedge clk); kem_operation = 2'd0; kem_start = 1'b1;
            @(posedge clk); #1;
            @(negedge clk); kem_start = 1'b0;
            rs = 0; pg = 0; dg = 0; cyc = 0;
            while (!kem_done) begin
                @(negedge clk);
                rng_valid = (rs < 64);
                rng_data  = (rs < 64) ? kg_seed[rs] : 8'd0;
                pub_out_ready = 1'b1;
                dk_out_ready  = 1'b1;
                #1;
                if (rng_valid && rng_ready) rs = rs + 1;
                if (pub_out_valid && pub_out_ready) begin
                    if (pg >= 1568 || pub_out_data !== ek_exp[pg] || pub_out_last !== (pg == 1567))
                        $fatal(1, "KeyGen ek mismatch at byte %0d", pg);
                    cap_ek[pg] = pub_out_data;
                    pg = pg + 1;
                end
                if (dk_out_valid && dk_out_ready) begin
                    if (dg >= 3168 || dk_out_data !== dk_exp[dg] || dk_out_last !== (dg == 3167))
                        $fatal(1, "KeyGen dk mismatch at byte %0d", dg);
                    cap_dk[dg] = dk_out_data;
                    dg = dg + 1;
                end
                @(posedge clk); #1; cyc = cyc + 1;
                if (cyc > 200000) $fatal(1, "KeyGen timeout");
            end
            @(negedge clk); rng_valid = 1'b0;
            if (kem_error || rs != 64 || pg != 1568 || dg != 3168 || gcm_key_loaded !== 1'b0)
                $fatal(1, "KeyGen post-check failed (gcm_key_loaded must stay 0)");
            $display("PASS [1/7] Party A ML-KEM-1024 KeyGen (ek=1568B, dk=3168B, gcm_key_loaded=0) cycles=%0d", cyc);
        end

        // ---------------------------------------------------------------------
        // STEP 2: Party B — ML-KEM-1024 Encaps(ek) -> ss_B internal to AES-256-GCM, ct -> pub_out
        // ---------------------------------------------------------------------
        begin : step2_encaps
            integer es, rs, pg, cyc;
            wait_kem_ready();
            @(negedge clk); kem_operation = 2'd1; kem_start = 1'b1;
            @(posedge clk); #1;
            @(negedge clk); kem_start = 1'b0;
            es = 0; rs = 0; pg = 0; cyc = 0;
            while (!kem_done) begin
                @(negedge clk);
                kem_in_valid = (es < 1568);
                kem_in_data  = (es < 1568) ? cap_ek[es] : 8'd0;
                kem_in_last  = (es == 1567);
                rng_valid    = (rs < 32);
                rng_data     = (rs < 32) ? enc_m[rs] : 8'd0;
                pub_out_ready = 1'b1;
                #1;
                if (dk_out_valid) $fatal(1, "SECURITY VIOLATION: dk_out_valid asserted during Encaps!");
                if (kem_in_valid && kem_in_ready) es = es + 1;
                if (rng_valid && rng_ready)       rs = rs + 1;
                if (pub_out_valid && pub_out_ready) begin
                    if (pg >= 1568 || pub_out_data !== ct_exp[pg] || pub_out_last !== (pg == 1567))
                        $fatal(1, "Encaps ct mismatch at byte %0d", pg);
                    cap_ct[pg] = pub_out_data;
                    pg = pg + 1;
                end
                @(posedge clk); #1; cyc = cyc + 1;
                if (cyc > 200000) $fatal(1, "Encaps timeout");
            end
            @(negedge clk); kem_in_valid = 1'b0; rng_valid = 1'b0;
            if (kem_error || es != 1568 || rs != 32 || pg != 1568 || !gcm_key_loaded || gcm_key_err)
                $fatal(1, "Encaps completion / internal ss_B load failed");
            $display("PASS [2/7] Party B ML-KEM-1024 Encaps (ss_B internal->GCM, 0 external leakage, ct=1568B) cycles=%0d", cyc);
        end

        // ---------------------------------------------------------------------
        // STEP 3: Party B — AES-256-GCM Encrypt using internal ss_B
        // ---------------------------------------------------------------------
        run_gcm(1'b0, 128'd0, 1'b0, 1'b0, 1'b1);
        $display("PASS [3/7] Party B AES-256-GCM Encrypt (22B AAD + 53B PT -> OpenSSL 3.5.4 exact CT & Tag)");

        // ---------------------------------------------------------------------
        // STEP 4: Session Zeroize between Party B and Party A
        // ---------------------------------------------------------------------
        @(negedge clk); sys_zeroize = 1'b1;
        @(posedge clk); #1;
        if (gcm_key_loaded !== 1'b0 || gcm_tag_valid !== 1'b0 ||
            dut.u_aes_gcm.key_reg !== 256'd0 ||
            dut.u_aes_gcm.u_key_loader.key_out !== 256'd0 ||
            dut.u_aes_gcm.u_ghash.h_reg !== 128'd0)
            $fatal(1, "sys_zeroize failed to wipe hybrid AES-256-GCM state");
        @(negedge clk); sys_zeroize = 1'b0;
        $display("PASS [4/7] sys_zeroize wiped internal ss_B, key_reg, H, GHASH & Tag registers");

        // ---------------------------------------------------------------------
        // STEP 5: Party A — ML-KEM-1024 Decaps(dk, ct) -> ss_A internal to AES-256-GCM
        // ---------------------------------------------------------------------
        begin : step5_decaps
            integer es, cyc;
            wait_kem_ready();
            @(negedge clk); kem_operation = 2'd2; kem_start = 1'b1;
            @(posedge clk); #1;
            @(negedge clk); kem_start = 1'b0;
            es = 0; cyc = 0;
            while (!kem_done) begin
                @(negedge clk);
                kem_in_valid = (es < 4736);
                kem_in_data  = (es < 3168) ? cap_dk[es] : ((es < 4736) ? cap_ct[es - 3168] : 8'd0);
                kem_in_last  = (es == 4735);
                #1;
                if (pub_out_valid || dk_out_valid)
                    $fatal(1, "SECURITY VIOLATION: external output asserted during Decaps!");
                if (kem_in_valid && kem_in_ready) es = es + 1;
                @(posedge clk); #1; cyc = cyc + 1;
                if (cyc > 250000) $fatal(1, "Decaps timeout");
            end
            @(negedge clk); kem_in_valid = 1'b0;
            if (kem_error || es != 4736 || !gcm_key_loaded || gcm_key_err)
                $fatal(1, "Decaps completion / internal ss_A load failed");
            $display("PASS [5/7] Party A ML-KEM-1024 Decaps (ss_A internal->GCM, 0 external output) cycles=%0d", cyc);
        end

        // ---------------------------------------------------------------------
        // STEP 6: Party A — AES-256-GCM Decrypt (Valid) + Tamper Tests (CT, Tag, AAD)
        // ---------------------------------------------------------------------
        run_gcm(1'b1, tx_tag_cap, 1'b0, 1'b0, 1'b1);
        $display("PASS [6/7] Party A AES-256-GCM Decrypt (plaintext matched 100%%, auth_ok=1)");

        run_gcm(1'b1, tx_tag_cap,          1'b0, 1'b1, 1'b0); // Ciphertext 1-bit tamper
        run_gcm(1'b1, tx_tag_cap ^ 128'h1, 1'b0, 1'b0, 1'b0); // Tag 1-bit tamper
        run_gcm(1'b1, tx_tag_cap,          1'b1, 1'b0, 1'b0); // AAD 1-bit tamper

        // ---------------------------------------------------------------------
        // STEP 7: Tampered KEM ct -> ML-KEM Implicit Rejection (ss_bad) -> GCM auth_fail=1
        // ---------------------------------------------------------------------
        begin : step7_kem_tamper
            integer es, cyc;
            cap_ct[100] = cap_ct[100] ^ 8'h01; // Flip 1 bit of ML-KEM ciphertext
            wait_kem_ready();
            @(negedge clk); kem_operation = 2'd2; kem_start = 1'b1;
            @(posedge clk); #1;
            @(negedge clk); kem_start = 1'b0;
            es = 0; cyc = 0;
            while (!kem_done) begin
                @(negedge clk);
                kem_in_valid = (es < 4736);
                kem_in_data  = (es < 3168) ? cap_dk[es] : ((es < 4736) ? cap_ct[es - 3168] : 8'd0);
                kem_in_last  = (es == 4735);
                #1;
                if (pub_out_valid || dk_out_valid)
                    $fatal(1, "SECURITY VIOLATION: external output during tampered Decaps!");
                if (kem_in_valid && kem_in_ready) es = es + 1;
                @(posedge clk); #1; cyc = cyc + 1;
                if (cyc > 250000) $fatal(1, "Tampered Decaps timeout");
            end
            @(negedge clk); kem_in_valid = 1'b0;
            if (kem_error || !gcm_key_loaded)
                $fatal(1, "Tampered Decaps should complete silently with implicit-rejection ss_bad");
            // Now AES-256-GCM decrypt with ss_bad MUST reject the authentic CT/Tag!
            run_gcm(1'b1, tx_tag_cap, 1'b0, 1'b0, 1'b0);
            $display("PASS [7/7] All 4 tamper tests rejected (GCM CT, Tag, AAD + ML-KEM ct implicit rejection) decaps_cycles=%0d", cyc);
        end

        $display("PASS tb_pqc_cnsa2_hybrid: End-to-end ML-KEM-1024 + AES-256-GCM CNSA 2.0 hybrid verified");
        $finish;
    end

    initial begin #200000000; $fatal(1, "Global timeout in tb_pqc_cnsa2_hybrid"); end
endmodule
