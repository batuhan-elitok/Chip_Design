`timescale 1ns/1ps
module tb_aes256_gcm;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst_n          = 1'b0;
    reg         zeroize        = 1'b0;
    reg         use_sec_key    = 1'b0;
    reg [255:0] ext_key        = 256'd0;
    reg         sec_key_accept = 1'b0;
    reg         sec_key_abort  = 1'b0;
    reg         sec_key_valid  = 1'b0;
    reg [7:0]   sec_key_data   = 8'd0;
    reg         sec_key_last   = 1'b0;
    wire        sec_key_ready;
    wire        key_loaded;
    wire        key_err;

    reg         start          = 1'b0;
    reg         mode_dec       = 1'b0;
    reg         has_aad        = 1'b0;
    reg         has_data       = 1'b0;
    reg [95:0]  iv             = 96'd0;
    reg [127:0] exp_tag        = 128'd0;
    wire        ready;
    wire        busy;
    wire        done;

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

    wire [127:0] tag_out;
    wire         tag_valid;
    wire         auth_ok;
    wire         auth_fail;

    aes256_gcm_top dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .zeroize       (zeroize),
        .use_sec_key   (use_sec_key),
        .ext_key       (ext_key),
        .sec_key_accept(sec_key_accept),
        .sec_key_abort (sec_key_abort),
        .sec_key_valid (sec_key_valid),
        .sec_key_data  (sec_key_data),
        .sec_key_last  (sec_key_last),
        .sec_key_ready (sec_key_ready),
        .key_loaded    (key_loaded),
        .key_err       (key_err),
        .start         (start),
        .mode_dec      (mode_dec),
        .has_aad       (has_aad),
        .has_data      (has_data),
        .iv            (iv),
        .exp_tag       (exp_tag),
        .ready         (ready),
        .busy          (busy),
        .done          (done),
        .s_axis_tdata  (s_tdata),
        .s_axis_tkeep  (s_tkeep),
        .s_axis_tlast  (s_tlast),
        .s_axis_tuser  (s_tuser),
        .s_axis_tvalid (s_tvalid),
        .s_axis_tready (s_tready),
        .m_axis_tdata  (m_tdata),
        .m_axis_tkeep  (m_tkeep),
        .m_axis_tlast  (m_tlast),
        .m_axis_tvalid (m_tvalid),
        .m_axis_tready (m_tready),
        .tag_out       (tag_out),
        .tag_valid     (tag_valid),
        .auth_ok       (auth_ok),
        .auth_fail     (auth_fail)
    );

    // Output stall-stability checker (AXI-Stream contract)
    reg         was_stalled = 1'b0;
    reg [127:0] held_data   = 128'd0;
    reg [15:0]  held_keep   = 16'd0;
    reg         held_last   = 1'b0;

    always @(posedge clk) begin
        if (!rst_n || zeroize) begin
            was_stalled <= 1'b0;
        end else begin
            if (was_stalled) begin
                if (!m_tvalid || m_tdata !== held_data || m_tkeep !== held_keep || m_tlast !== held_last)
                    $fatal(1, "AXI-Stream master output changed during backpressure stall");
            end
            was_stalled <= m_tvalid && !m_tready;
            held_data   <= m_tdata;
            held_keep   <= m_tkeep;
            held_last   <= m_tlast;
        end
    end

    // Storage for one vector
    reg [255:0] v_key;
    reg [95:0]  v_iv;
    reg [127:0] v_tag;
    integer     v_naad, v_ndata;
    reg [127:0] v_aad_d [0:31];
    reg [15:0]  v_aad_k [0:31];
    reg [127:0] v_pt_d  [0:31];
    reg [127:0] v_ct_d  [0:31];
    reg [15:0]  v_dat_k [0:31];

    task load_sec_key(input [255:0] k, input integer nbytes);
        integer b;
        begin
            @(negedge clk);
            sec_key_accept = 1'b1;
            for (b = 0; b < nbytes; b = b + 1) begin
                sec_key_valid = 1'b1;
                sec_key_data  = (b < 32) ? k[(31 - b)*8 +: 8] : 8'hAA;
                sec_key_last  = (b == nbytes - 1);
                @(posedge clk);
                while (!sec_key_ready) @(posedge clk);
                @(negedge clk);
            end
            sec_key_valid  = 1'b0;
            sec_key_last   = 1'b0;
            sec_key_accept = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task run_gcm_session(
        input         dec,
        input         use_sk,
        input         apply_backpressure,
        input [255:0] k,
        input [95:0]  iv_in,
        input [127:0] exp_tag_in,
        input integer naad,
        input integer ndata,
        input         flip_aad,
        input         flip_ct,
        input         expect_auth_ok,
        output integer elapsed_cycles
    );
        integer ai, di, oi, cyc;
        reg [127:0] out_cap [0:31];
        reg [15:0]  keep_cap [0:31];
        reg         last_cap [0:31];
        reg [127:0] cur_data;
        begin
            if (use_sk) begin
                load_sec_key(k, 32);
                if (!key_loaded || key_err) $fatal(1, "sec_key load failed");
            end

            @(negedge clk);
            use_sec_key = use_sk;
            ext_key     = use_sk ? 256'd0 : k;
            mode_dec    = dec;
            has_aad     = (naad > 0);
            has_data    = (ndata > 0);
            iv          = iv_in;
            exp_tag     = exp_tag_in;
            start       = 1'b1;
            m_tready    = 1'b1;
            #1;
            if (!ready) $fatal(1, "DUT not ready before start");
            @(posedge clk); #1;
            if (!busy) $fatal(1, "DUT did not enter busy after start");
            @(negedge clk);
            start = 1'b0;

            ai = 0; di = 0; oi = 0; cyc = 0;
            while (!done) begin
                @(negedge clk);
                // Drive input AAD then Data
                if (ai < naad) begin
                    cur_data = v_aad_d[ai];
                    if (flip_aad && ai == 0) cur_data[127] = ~cur_data[127];
                    s_tdata  = cur_data;
                    s_tkeep  = v_aad_k[ai];
                    s_tlast  = (ai == naad - 1);
                    s_tuser  = 1'b1;
                    s_tvalid = 1'b1;
                end else if (di < ndata) begin
                    cur_data = dec ? v_ct_d[di] : v_pt_d[di];
                    if (flip_ct && dec && di == 0) cur_data[127] = ~cur_data[127];
                    s_tdata  = cur_data;
                    s_tkeep  = v_dat_k[di];
                    s_tlast  = (di == ndata - 1);
                    s_tuser  = 1'b0;
                    s_tvalid = 1'b1;
                end else begin
                    s_tvalid = 1'b0;
                    s_tlast  = 1'b0;
                    s_tuser  = 1'b0;
                end

                // Optional backpressure pattern
                if (apply_backpressure) begin
                    m_tready = ((cyc % 7) == 0);
                end else begin
                    m_tready = 1'b1;
                end

                // Sample exact pre-posedge handshakes after combinational ready settles
                #1;
                if (s_tvalid && s_tready) begin
                    if (s_tuser) ai = ai + 1;
                    else         di = di + 1;
                end
                if (m_tvalid && m_tready) begin
                    out_cap[oi]  = m_tdata;
                    keep_cap[oi] = m_tkeep;
                    last_cap[oi] = m_tlast;
                    oi = oi + 1;
                end

                @(posedge clk); #1;
                cyc = cyc + 1;
                if (cyc > 20000) $fatal(1, "GCM session timeout");
            end

            @(negedge clk);
            s_tvalid = 1'b0;
            m_tready = 1'b1;
            elapsed_cycles = cyc;

            if (ai != naad || di != ndata || oi != ndata)
                $fatal(1, "Beat count mismatch ai=%0d/%0d di=%0d/%0d oi=%0d/%0d", ai, naad, di, ndata, oi, ndata);
            if (!tag_valid) $fatal(1, "tag_valid not asserted on done");

            if (!dec) begin
                if (auth_ok || auth_fail) $fatal(1, "auth flags must be 0 in encrypt mode");
                if (tag_out !== v_tag) $fatal(1, "Encrypt tag mismatch got=%032h exp=%032h", tag_out, v_tag);
                for (oi = 0; oi < ndata; oi = oi + 1) begin
                    if (out_cap[oi] !== v_ct_d[oi] || keep_cap[oi] !== v_dat_k[oi] || last_cap[oi] !== (oi == ndata - 1))
                        $fatal(1, "Encrypt CT mismatch beat %0d: got=%032h exp=%032h", oi, out_cap[oi], v_ct_d[oi]);
                end
            end else begin
                if (expect_auth_ok) begin
                    if (!auth_ok || auth_fail) $fatal(1, "Valid decrypt rejected! calc_tag=%032h exp=%032h", tag_out, exp_tag_in);
                    for (oi = 0; oi < ndata; oi = oi + 1) begin
                        if (out_cap[oi] !== v_pt_d[oi] || keep_cap[oi] !== v_dat_k[oi] || last_cap[oi] !== (oi == ndata - 1))
                            $fatal(1, "Decrypt PT mismatch beat %0d: got=%032h exp=%032h", oi, out_cap[oi], v_pt_d[oi]);
                    end
                end else begin
                    if (auth_ok || !auth_fail) $fatal(1, "Tampered decrypt was NOT rejected!");
                end
            end
        end
    endtask

    integer fd, nvec, rc, vi, bi;
    integer cyc_enc, cyc_dec_ok, cyc_dec_bad;
    integer enc_cnt = 0, dec_cnt = 0, tamper_cnt = 0;

    initial begin
        fd = $fopen("tb/vectors/aes256_gcm_vectors.txt", "r");
        if (fd == 0) $fatal(1, "Cannot open tb/vectors/aes256_gcm_vectors.txt");
        rc = $fscanf(fd, "%d", nvec);
        if (rc != 1 || nvec < 4) $fatal(1, "Invalid GCM vector count");

        @(negedge clk); rst_n = 1'b0;
        repeat (4) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;
        @(posedge clk); #1;

        for (vi = 0; vi < nvec; vi = vi + 1) begin
            rc = $fscanf(fd, "%h %h %d %d %h", v_key, v_iv, v_naad, v_ndata, v_tag);
            if (rc != 5) $fatal(1, "GCM vector header error at %0d", vi);
            for (bi = 0; bi < v_naad; bi = bi + 1) begin
                rc = $fscanf(fd, "%h %h", v_aad_d[bi], v_aad_k[bi]);
                if (rc != 2) $fatal(1, "AAD read error at vec %0d beat %0d", vi, bi);
            end
            for (bi = 0; bi < v_ndata; bi = bi + 1) begin
                rc = $fscanf(fd, "%h %h %h", v_pt_d[bi], v_ct_d[bi], v_dat_k[bi]);
                if (rc != 3) $fatal(1, "Data read error at vec %0d beat %0d", vi, bi);
            end

            // Encrypt (alternating standalone vs sec_key loader, and backpressure stalls)
            run_gcm_session(1'b0, (vi % 2 == 1), (vi % 3 == 0), v_key, v_iv, 128'd0,
                            v_naad, v_ndata, 1'b0, 1'b0, 1'b1, cyc_enc);
            enc_cnt = enc_cnt + 1;

            // Decrypt valid (constant-time baseline)
            run_gcm_session(1'b1, (vi % 2 == 0), 1'b0, v_key, v_iv, v_tag,
                            v_naad, v_ndata, 1'b0, 1'b0, 1'b1, cyc_dec_ok);
            dec_cnt = dec_cnt + 1;

            // Tamper 1: 1-bit Tag flip (must take IDENTICAL cycles as valid decrypt!)
            run_gcm_session(1'b1, (vi % 2 == 0), 1'b0, v_key, v_iv, v_tag ^ 128'h1,
                            v_naad, v_ndata, 1'b0, 1'b0, 1'b0, cyc_dec_bad);
            if (cyc_dec_bad != cyc_dec_ok)
                $fatal(1, "Non-constant-time decrypt detected! ok=%0d bad=%0d", cyc_dec_ok, cyc_dec_bad);
            tamper_cnt = tamper_cnt + 1;

            // Tamper 2: 1-bit Ciphertext flip (with backpressure!)
            if (v_ndata > 0) begin
                run_gcm_session(1'b1, 1'b0, 1'b1, v_key, v_iv, v_tag,
                                v_naad, v_ndata, 1'b0, 1'b1, 1'b0, cyc_dec_bad);
                tamper_cnt = tamper_cnt + 1;
            end

            // Tamper 3: 1-bit AAD flip
            if (v_naad > 0) begin
                run_gcm_session(1'b1, 1'b0, 1'b0, v_key, v_iv, v_tag,
                                v_naad, v_ndata, 1'b1, 1'b0, 1'b0, cyc_dec_bad);
                tamper_cnt = tamper_cnt + 1;
            end
        end
        $fclose(fd);

        // Secret-key loader malformed length & abort wipe tests
        load_sec_key(256'hdeadbeef, 16); // Too short (16B)
        if (key_loaded !== 1'b0 || key_err !== 1'b1 || dut.u_key_loader.key_out !== 256'd0)
            $fatal(1, "Short sec_key frame not rejected/wiped");

        load_sec_key(256'hcafebabe, 35); // Too long (35B)
        if (key_loaded !== 1'b0 || key_err !== 1'b1 || dut.u_key_loader.key_out !== 256'd0)
            $fatal(1, "Long sec_key frame not rejected/wiped");

        // Valid load then abort wipe
        load_sec_key(256'h0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef, 32);
        if (!key_loaded || key_err) $fatal(1, "Valid 32B sec_key failed after fault recovery");
        @(negedge clk); sec_key_abort = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); sec_key_abort = 1'b0;
        if (key_loaded !== 1'b0 || dut.u_key_loader.key_out !== 256'd0)
            $fatal(1, "sec_key_abort failed to wipe key_stream_loader");

        // Full zeroize test during active session
        load_sec_key(256'hfeffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308, 32);
        @(negedge clk);
        use_sec_key = 1'b1; mode_dec = 1'b0; has_aad = 1'b0; has_data = 1'b1;
        iv = 96'hcafebabefacedbaddecaf888; start = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); start = 1'b0;
        repeat (10) @(posedge clk);
        @(negedge clk); zeroize = 1'b1;
        @(posedge clk); #1;
        if (busy !== 1'b0 || key_loaded !== 1'b0 || tag_valid !== 1'b0 ||
            dut.key_reg !== 256'd0 || dut.ek_j0_reg !== 128'd0 ||
            dut.u_ghash.h_reg !== 128'd0 || dut.u_ghash.y_reg !== 128'd0 ||
            dut.u_key_loader.key_out !== 256'd0)
            $fatal(1, "Zeroize failed to wipe all AES-256-GCM secret registers");
        @(negedge clk); zeroize = 1'b0;

        $display("PASS tb_aes256_gcm: %0d enc, %0d dec, %0d tamper rejections (constant-time), backpressure, sec_key faults & zeroize verified",
                 enc_cnt, dec_cnt, tamper_cnt);
        $finish;
    end

    initial begin #10000000; $fatal(1, "Global timeout in tb_aes256_gcm"); end
endmodule
