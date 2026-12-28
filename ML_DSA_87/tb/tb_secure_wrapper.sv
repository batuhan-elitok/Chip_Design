`timescale 1ns/1ps
`default_nettype none
module tb_secure_wrapper;
    localparam integer PK_LEN    = 2592;
    localparam integer SK_LEN    = 4896;
    localparam integer SIG_LEN   = 4627;
    localparam integer MSG_P_LEN = 41;
    localparam integer CTX_P_LEN = 9;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [1:0]  op = 2'd0;
    reg         pure_mode = 1'b1;
    reg         sign_det = 1'b0;
    reg  [7:0]  ctx_len = 8'd0;
    reg  [12:0] msg_len = 13'd0;
    reg         zeroize_req = 1'b0;

    wire        busy, done, verify_ok, zeroized, fault_latched;

    reg         rng_valid = 1'b0;
    reg  [7:0]  rng_data = 8'd0;
    wire        rng_ready;
    reg         rng_fault = 1'b0;

    reg         in_valid = 1'b0;
    reg  [7:0]  in_data = 8'd0;
    wire        in_ready;

    wire        pub_valid, sec_valid;
    wire [7:0]  pub_data, sec_data;
    reg         pub_ready = 1'b0, sec_ready = 1'b0;

    always #5 clk = ~clk;

    // Production configuration: TEST_DETERMINISTIC = 0
    mldsa87_secure_wrapper #(.TEST_DETERMINISTIC(0)) dut (
        .clk(clk), .rst_n(rst_n),
        .start(start), .op(op), .pure_mode(pure_mode), .sign_deterministic(sign_det),
        .ctx_len(ctx_len), .msg_len(msg_len), .zeroize_req(zeroize_req),
        .busy(busy), .done(done), .verify_ok(verify_ok), .zeroized(zeroized), .fault_latched(fault_latched),
        .rng_valid(rng_valid), .rng_data(rng_data), .rng_ready(rng_ready), .rng_fault(rng_fault),
        .in_valid(in_valid), .in_data(in_data), .in_ready(in_ready),
        .pub_out_valid(pub_valid), .pub_out_data(pub_data), .pub_out_ready(pub_ready),
        .sec_out_valid(sec_valid), .sec_out_data(sec_data), .sec_out_ready(sec_ready)
    );

    reg [7:0] v_seed [0:31];
    reg [7:0] v_hrnd [0:31];
    reg [7:0] v_pk   [0:PK_LEN-1];
    reg [7:0] v_sk   [0:SK_LEN-1];
    reg [7:0] v_mp   [0:MSG_P_LEN-1];
    reg [7:0] v_cp   [0:CTX_P_LEN-1];
    reg [7:0] v_sp   [0:SIG_LEN-1];
    reg [7:0] v_sh   [0:SIG_LEN-1];

    integer i, cyc;

    task feed_host;
        input [7:0] b;
        begin
            @(negedge clk);
            while (!in_ready) begin
                in_valid = 1'b0;
                @(posedge clk);
                @(negedge clk);
            end
            in_valid = 1'b1; in_data = b;
            @(posedge clk);
        end
    endtask

    task feed_rng_32;
        input use_hedged;
        begin
            for (i = 0; i < 32; i = i + 1) begin
                @(negedge clk);
                while (!rng_ready) begin
                    rng_valid = 1'b0;
                    @(posedge clk);
                    @(negedge clk);
                end
                rng_valid = 1'b1;
                rng_data  = use_hedged ? v_hrnd[i] : v_seed[i];
                @(posedge clk);
            end
            @(negedge clk); rng_valid = 1'b0;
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

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // 1. Production KeyGen via TRNG + strict public/secret channel separation
        @(negedge clk);
        op = 2'd0; pure_mode = 1'b1; sign_det = 1'b0; ctx_len = 8'd0; msg_len = 13'd0; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;
        feed_rng_32(1'b0);

        // Verify pk exits ONLY on pub_out
        i = 0;
        while (i < PK_LEN) begin
            @(negedge clk); pub_ready = 1'b1; sec_ready = 1'b0; #1;
            if (sec_valid) begin $display("FAIL Wrapper leaked sec_valid during pk"); $fatal(1); end
            if (pub_valid) begin
                if (pub_data !== v_pk[i]) begin $display("FAIL Wrapper pk[%0d]", i); $fatal(1); end
                i = i + 1;
            end
            @(posedge clk);
        end
        // Verify sk exits ONLY on sec_out
        i = 0;
        while (i < SK_LEN) begin
            @(negedge clk); pub_ready = 1'b0; sec_ready = 1'b1; #1;
            if (pub_valid) begin $display("FAIL Wrapper leaked pub_valid during sk"); $fatal(1); end
            if (sec_valid) begin
                if (sec_data !== v_sk[i]) begin $display("FAIL Wrapper sk[%0d]", i); $fatal(1); end
                i = i + 1;
            end
            @(posedge clk);
        end
        @(negedge clk); pub_ready = 1'b0; sec_ready = 1'b0;
        while (!done) @(posedge clk);
        if (!zeroized || fault_latched) begin $display("FAIL Wrapper KeyGen status"); $fatal(1); end
        $display("  [1/4] Wrapper KeyGen  PASS (TRNG seed + pub/sec channel isolation + zeroize)");

        // 2. Production Hedged Sign via TRNG (sign_deterministic = 0)
        @(negedge clk);
        op = 2'd1; pure_mode = 1'b1; sign_det = 1'b0; ctx_len = CTX_P_LEN[7:0]; msg_len = MSG_P_LEN[12:0]; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;
        feed_rng_32(1'b1);
        for (i = 0; i < SK_LEN; i = i + 1) feed_host(v_sk[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) feed_host(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) feed_host(v_mp[i]);
        @(negedge clk); in_valid = 1'b0;

        i = 0;
        while (i < SIG_LEN) begin
            @(negedge clk); pub_ready = 1'b1; sec_ready = 1'b0; #1;
            if (sec_valid) begin $display("FAIL Wrapper sec_valid during Sign"); $fatal(1); end
            if (pub_valid) begin
                if (pub_data !== v_sh[i]) begin
                    $display("FAIL Wrapper Hedged Sign[%0d]: got=%02x exp=%02x", i, pub_data, v_sh[i]); $fatal(1);
                end
                i = i + 1;
            end
            @(posedge clk);
        end
        @(negedge clk); pub_ready = 1'b0;
        while (!done) @(posedge clk);
        $display("  [2/4] Wrapper Hedged  PASS (TRNG hedged Sign 4627B byte-exact)");

        // 3. Production Deterministic Sign (sign_deterministic = 1, zero RNG!)
        @(negedge clk);
        op = 2'd1; pure_mode = 1'b1; sign_det = 1'b1; ctx_len = CTX_P_LEN[7:0]; msg_len = MSG_P_LEN[12:0]; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;
        for (i = 0; i < SK_LEN; i = i + 1) feed_host(v_sk[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) feed_host(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) feed_host(v_mp[i]);
        @(negedge clk); in_valid = 1'b0;

        i = 0;
        while (i < SIG_LEN) begin
            @(negedge clk); pub_ready = 1'b1; #1;
            if (pub_valid) begin
                if (pub_data !== v_sp[i]) begin
                    $display("FAIL Wrapper Det Sign[%0d]", i); $fatal(1);
                end
                i = i + 1;
            end
            @(posedge clk);
        end
        @(negedge clk); pub_ready = 1'b0;
        while (!done) @(posedge clk);
        $display("  [3/4] Wrapper DetSign PASS (Deterministic Sign 4627B, 0 RNG bytes consumed)");

        // 4. RNG fault mid-KeyGen -> latch fault + immediate parallel zeroize + recovery via zeroize_req
        @(negedge clk);
        op = 2'd0; sign_det = 1'b0; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;
        // Feed 5 RNG bytes then assert rng_fault
        for (i = 0; i < 5; i = i + 1) begin
            @(negedge clk); rng_valid = 1'b1; rng_data = v_seed[i]; @(posedge clk);
        end
        @(negedge clk); rng_valid = 1'b0; rng_fault = 1'b1;
        @(posedge clk);
        @(negedge clk); rng_fault = 1'b0;

        cyc = 0;
        while (!done) begin
            @(posedge clk);
            cyc = cyc + 1;
            if (cyc > 10000) begin $display("FAIL Wrapper fault-abort zeroize timeout"); $fatal(1); end
        end
        if (!fault_latched || !zeroized) begin
            $display("FAIL Wrapper fault_latched=%0b zeroized=%0b", fault_latched, zeroized); $fatal(1);
        end

        // Clear fault with zeroize_req and confirm clean Verify still works
        @(negedge clk); zeroize_req = 1'b1; @(posedge clk);
        @(negedge clk); zeroize_req = 1'b0; @(posedge clk);
        if (fault_latched) begin $display("FAIL zeroize_req did not clear fault_latched"); $fatal(1); end

        @(negedge clk);
        op = 2'd2; pure_mode = 1'b1; ctx_len = CTX_P_LEN[7:0]; msg_len = MSG_P_LEN[12:0]; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;
        for (i = 0; i < PK_LEN; i = i + 1) feed_host(v_pk[i]);
        for (i = 0; i < SIG_LEN; i = i + 1) feed_host(v_sh[i]);
        for (i = 0; i < CTX_P_LEN; i = i + 1) feed_host(v_cp[i]);
        for (i = 0; i < MSG_P_LEN; i = i + 1) feed_host(v_mp[i]);
        @(negedge clk); in_valid = 1'b0;
        while (!done) @(posedge clk);
        if (!verify_ok || !zeroized) begin $display("FAIL Wrapper post-recovery Verify"); $fatal(1); end
        $display("  [4/4] Wrapper Fault   PASS (rng_fault -> %0d-cyc parallel zeroize -> recovery Verify OK)", cyc);

        $display("PASS tb_secure_wrapper: Production wrapper (TEST_DETERMINISTIC=0) verified!");
        $finish;
    end
endmodule
`default_nettype wire
