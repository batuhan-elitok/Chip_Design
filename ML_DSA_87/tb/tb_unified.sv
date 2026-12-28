`timescale 1ns/1ps
`default_nettype none
module tb_unified;
    localparam integer PK_LEN  = 2592;
    localparam integer SK_LEN  = 4896;
    localparam integer SIG_LEN = 4627;
    localparam integer MSG_P_LEN = 41;
    localparam integer CTX_P_LEN = 9;
    localparam integer MSG_I_LEN = 30;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [1:0]  op = 2'd0;
    reg         pure_mode = 1'b1;
    reg  [7:0]  ctx_len = 8'd0;
    reg  [12:0] msg_len = 13'd0;
    reg         abort = 1'b0;

    wire        busy, done, verify_ok, zeroized;
    reg         in_valid = 1'b0;
    reg  [7:0]  in_data = 8'd0;
    wire        in_ready;
    wire        out_valid, out_is_secret;
    wire [7:0]  out_data;
    reg         out_ready = 1'b0;

    always #5 clk = ~clk;

    mldsa87_unified_core dut (
        .clk(clk), .rst_n(rst_n), .start(start), .op(op),
        .pure_mode(pure_mode), .ctx_len(ctx_len), .msg_len(msg_len), .abort(abort),
        .busy(busy), .done(done), .verify_ok(verify_ok), .zeroized(zeroized),
        .in_valid(in_valid), .in_data(in_data), .in_ready(in_ready),
        .out_valid(out_valid), .out_data(out_data), .out_is_secret(out_is_secret), .out_ready(out_ready)
    );

    reg [7:0] v_seed [0:31];
    reg [7:0] v_pk   [0:PK_LEN-1];
    reg [7:0] v_sk   [0:SK_LEN-1];
    reg [7:0] v_mp   [0:MSG_P_LEN-1];
    reg [7:0] v_cp   [0:CTX_P_LEN-1];
    reg [7:0] v_sp   [0:SIG_LEN-1];
    reg [7:0] v_mi   [0:MSG_I_LEN-1];
    reg [7:0] v_si   [0:SIG_LEN-1];
    reg [7:0] bad_sig[0:SIG_LEN-1];

    integer i, cyc, kg_cyc, sgp_cyc, vrp_cyc, sgi_cyc, vri_cyc;

    task feed_byte;
        input [7:0] b;
        begin
            @(negedge clk);
            while (!in_ready) begin
                in_valid = 1'b0;
                @(posedge clk);
                cyc = cyc + 1;
                @(negedge clk);
            end
            in_valid = 1'b1;
            in_data  = b;
            @(posedge clk);
            cyc = cyc + 1;
        end
    endtask

    task run_verify_case;
        input        pmode;
        input [7:0]  clen;
        input [12:0] mlen;
        input        use_bad_sig;
        input        use_int_msg;
        input        exp_ok;
        input [255:0] label;
        begin
            cyc = 0;
            @(negedge clk);
            op = 2'd2; pure_mode = pmode; ctx_len = clen; msg_len = mlen; start = 1'b1;
            @(posedge clk); cyc = cyc + 1;
            @(negedge clk); start = 1'b0;

            for (i = 0; i < PK_LEN; i = i + 1) feed_byte(v_pk[i]);
            for (i = 0; i < SIG_LEN; i = i + 1) begin
                if (use_bad_sig) feed_byte(bad_sig[i]);
                else if (use_int_msg) feed_byte(v_si[i]);
                else feed_byte(v_sp[i]);
            end
            for (i = 0; i < clen; i = i + 1) feed_byte(v_cp[i]);
            for (i = 0; i < mlen; i = i + 1) begin
                if (use_int_msg) feed_byte(v_mi[i]);
                else feed_byte(v_mp[i]);
            end
            @(negedge clk); in_valid = 1'b0;

            while (!done) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (cyc > 3000000) begin
                    $display("FAIL tb_unified verify timeout (%0s)", label);
                    $fatal(1);
                end
            end
            if (verify_ok !== exp_ok || !zeroized) begin
                $display("FAIL tb_unified verify (%0s): got verify_ok=%0b exp=%0b zeroized=%0b", label, verify_ok, exp_ok, zeroized);
                $fatal(1);
            end
        end
    endtask

    initial begin
        $readmemh("tb/vectors/e2e_seed.hex",     v_seed);
        $readmemh("tb/vectors/e2e_pk.hex",       v_pk);
        $readmemh("tb/vectors/e2e_sk.hex",       v_sk);
        $readmemh("tb/vectors/e2e_msg_pure.hex", v_mp);
        $readmemh("tb/vectors/e2e_ctx_pure.hex", v_cp);
        $readmemh("tb/vectors/e2e_sig_pure.hex", v_sp);
        $readmemh("tb/vectors/e2e_msg_int.hex",  v_mi);
        $readmemh("tb/vectors/e2e_sig_int.hex",  v_si);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // =====================================================================
        // 1. KeyGen byte-exact vs OpenSSL 3.5.4
        // =====================================================================
        cyc = 0;
        @(negedge clk);
        op = 2'd0; pure_mode = 1'b1; ctx_len = 8'd0; msg_len = 13'd0; start = 1'b1;
        @(posedge clk); cyc = cyc + 1;
        @(negedge clk); start = 1'b0;
        for (i = 0; i < 32; i = i + 1) feed_byte(v_seed[i]);
        @(negedge clk); in_valid = 1'b0;

        // Read pk (2592B, public)
        i = 0;
        while (i < PK_LEN) begin
            @(negedge clk); out_ready = 1'b1; #1;
            if (out_valid) begin
                if (out_is_secret !== 1'b0) begin
                    $display("FAIL KeyGen pk byte %0d tagged secret!", i); $fatal(1);
                end
                if (out_data !== v_pk[i]) begin
                    $display("FAIL KeyGen pk[%0d]: got=%02x exp=%02x", i, out_data, v_pk[i]); $fatal(1);
                end
                i = i + 1;
            end
            @(posedge clk); cyc = cyc + 1;
            if (cyc > 3000000) begin $display("FAIL KeyGen pk timeout"); $fatal(1); end
        end

        // Read sk (4896B, secret)
        i = 0;
        while (i < SK_LEN) begin
            @(negedge clk); out_ready = 1'b1; #1;
            if (out_valid) begin
                if (out_is_secret !== 1'b1) begin
                    $display("FAIL KeyGen sk byte %0d tagged public!", i); $fatal(1);
                end
                if (out_data !== v_sk[i]) begin
                    $display("FAIL KeyGen sk[%0d]: got=%02x exp=%02x", i, out_data, v_sk[i]); $fatal(1);
                end
                i = i + 1;
            end
            @(posedge clk); cyc = cyc + 1;
            if (cyc > 3000000) begin $display("FAIL KeyGen sk timeout"); $fatal(1); end
        end
        @(negedge clk); out_ready = 1'b0;
        while (!done) begin @(posedge clk); cyc = cyc + 1; end
        if (!zeroized) begin $display("FAIL KeyGen did not auto-zeroize"); $fatal(1); end
        kg_cyc = cyc;
        $display("  [1/5] KeyGen  PASS (pk=2592B, sk=4896B byte-exact, auto-zeroized, %0d cycles)", kg_cyc);

        // =====================================================================
        // 2. Pure Sign (with context SUBU_ASIC, deterministic, OpenSSL 3.5.4)
        // =====================================================================
        cyc = 0;
        @(negedge clk);
        op = 2'd1; pure_mode = 1'b1; ctx_len = CTX_P_LEN[7:0]; msg_len = MSG_P_LEN[12:0]; start = 1'b1;
        @(posedge clk); cyc = cyc + 1;
        @(negedge clk); start = 1'b0;
        for (i = 0; i < 32; i = i + 1) feed_byte(8'h00);
        for (i = 0; i < SK_LEN; i = i + 1) feed_byte(v_sk[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) feed_byte(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) feed_byte(v_mp[i]);
        @(negedge clk); in_valid = 1'b0;

        i = 0;
        while (i < SIG_LEN) begin
            @(negedge clk); out_ready = 1'b1; #1;
            if (out_valid) begin
                if (out_is_secret !== 1'b0) begin $display("FAIL Sign sig tagged secret"); $fatal(1); end
                if (out_data !== v_sp[i]) begin
                    $display("FAIL Pure Sign sig[%0d]: got=%02x exp=%02x", i, out_data, v_sp[i]); $fatal(1);
                end
                i = i + 1;
            end
            @(posedge clk); cyc = cyc + 1;
            if (cyc > 25000000) begin $display("FAIL Pure Sign timeout"); $fatal(1); end
        end
        @(negedge clk); out_ready = 1'b0;
        while (!done) begin @(posedge clk); cyc = cyc + 1; end
        sgp_cyc = cyc;
        $display("  [2/5] Sign    PASS (Pure+ctx, 4627B byte-exact vs OpenSSL, %0d cycles)", sgp_cyc);

        // =====================================================================
        // 3. Pure Verify (valid + tampered c_tilde + tampered hint pad)
        // =====================================================================
        run_verify_case(1'b1, CTX_P_LEN[7:0], MSG_P_LEN[12:0], 1'b0, 1'b0, 1'b1, "pure_valid");
        vrp_cyc = cyc;
        $display("  [3/5] Verify  PASS (Pure+ctx valid, %0d cycles)", vrp_cyc);

        for (i = 0; i < SIG_LEN; i = i + 1) bad_sig[i] = v_sp[i];
        bad_sig[0] = bad_sig[0] ^ 8'h01;
        run_verify_case(1'b1, CTX_P_LEN[7:0], MSG_P_LEN[12:0], 1'b1, 1'b0, 1'b0, "tamper_ctilde");

        for (i = 0; i < SIG_LEN; i = i + 1) bad_sig[i] = v_sp[i];
        bad_sig[4544 + 74] = 8'h55; // non-zero hint padding byte
        run_verify_case(1'b1, CTX_P_LEN[7:0], MSG_P_LEN[12:0], 1'b1, 1'b0, 1'b0, "tamper_hint_pad");
        $display("  [4/5] Tamper  PASS (c_tilde & hint-padding tamper cleanly rejected)");

        // =====================================================================
        // 4. Internal Mode Sign & Verify (FIPS 204 ACVP / message-encoding:0)
        // =====================================================================
        cyc = 0;
        @(negedge clk);
        op = 2'd1; pure_mode = 1'b0; ctx_len = 8'd0; msg_len = MSG_I_LEN[12:0]; start = 1'b1;
        @(posedge clk); cyc = cyc + 1;
        @(negedge clk); start = 1'b0;
        for (i = 0; i < 32; i = i + 1) feed_byte(8'h00);
        for (i = 0; i < SK_LEN; i = i + 1) feed_byte(v_sk[i]);
        for (i = 0; i < MSG_I_LEN; i = i + 1) feed_byte(v_mi[i]);
        @(negedge clk); in_valid = 1'b0;

        i = 0;
        while (i < SIG_LEN) begin
            @(negedge clk); out_ready = 1'b1; #1;
            if (out_valid) begin
                if (out_data !== v_si[i]) begin
                    $display("FAIL Internal Sign sig[%0d]: got=%02x exp=%02x", i, out_data, v_si[i]); $fatal(1);
                end
                i = i + 1;
            end
            @(posedge clk); cyc = cyc + 1;
            if (cyc > 25000000) begin $display("FAIL Internal Sign timeout"); $fatal(1); end
        end
        @(negedge clk); out_ready = 1'b0;
        while (!done) begin @(posedge clk); cyc = cyc + 1; end
        sgi_cyc = cyc;

        run_verify_case(1'b0, 8'd0, MSG_I_LEN[12:0], 1'b0, 1'b1, 1'b1, "internal_valid");
        vri_cyc = cyc;
        $display("  [5/5] Intern  PASS (FIPS 204 Internal Sign=%0d cyc, Verify=%0d cyc)", sgi_cyc, vri_cyc);

        $display("PASS tb_unified: End-to-end KeyGen, Pure+Internal Sign & Verify byte-exact vs OpenSSL 3.5.4!");
        $finish;
    end
endmodule
`default_nettype wire
