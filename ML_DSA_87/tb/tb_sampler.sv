`timescale 1ns/1ps
`default_nettype none
module tb_sampler;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;

    // Keccak control
    reg         k_abort = 1'b0, k_start = 1'b0;
    reg  [1:0]  k_mode = 2'd0;
    reg  [31:0] k_mlen = 32'd0, k_xlen = 32'd0;
    reg         k_in_v = 1'b0;
    reg  [7:0]  k_in_d = 8'd0;
    wire        k_sready, k_busy, k_in_r, k_out_v, k_done;
    wire [7:0]  k_out_d;

    // Sampler control
    reg         s_start = 1'b0;
    reg  [1:0]  s_mode = 2'd0;
    reg  [5:0]  s_dst = 6'd0;
    wire        s_busy, s_done, s_ready;

    reg         host_en = 1'b0, host_we = 1'b0;
    reg  [13:0] host_addr = 14'd0;
    wire        pa_en, pa_we, pb_en, pb_we;
    wire [13:0] pa_addr, pb_addr;
    wire [23:0] pa_din, pb_din, pa_dout, pb_dout;

    always #5 clk = ~clk;

    keccak_sponge u_keccak (
        .clk(clk), .rst_n(rst_n), .abort(k_abort), .start(k_start),
        .mode(k_mode), .msg_len(k_mlen), .xof_len(k_xlen),
        .start_ready(k_sready), .busy(k_busy),
        .in_valid(k_in_v), .in_data(k_in_d), .in_ready(k_in_r),
        .out_valid(k_out_v), .out_data(k_out_d), .out_ready(s_ready),
        .done(k_done)
    );

    dp_bram_sync #(.DEPTH(16384), .ADDR_W(14), .DATA_W(24)) u_pmem (
        .clk(clk),
        .en_a(s_busy ? pa_en : host_en),
        .we_a(s_busy ? pa_we : host_we),
        .addr_a(s_busy ? pa_addr : host_addr),
        .din_a(pa_din),
        .dout_a(pa_dout),
        .en_b(s_busy ? pb_en : 1'b0),
        .we_b(s_busy ? pb_we : 1'b0),
        .addr_b(pb_addr),
        .din_b(pb_din),
        .dout_b(pb_dout)
    );

    mldsa_sampler dut (
        .clk(clk), .rst_n(rst_n), .start(s_start), .mode(s_mode), .dst_slot(s_dst),
        .busy(s_busy), .done(s_done),
        .s_valid(k_out_v), .s_data(k_out_d), .s_ready(s_ready),
        .pa_en(pa_en), .pa_we(pa_we), .pa_addr(pa_addr), .pa_din(pa_din), .pa_dout(pa_dout),
        .pb_en(pb_en), .pb_we(pb_we), .pb_addr(pb_addr), .pb_din(pb_din)
    );

    reg [7:0]  v_rho [0:31], v_rhop [0:63], v_rhopp [0:63], v_ctilde [0:63];
    reg [23:0] exp_ntt [0:255], exp_eta [0:255], exp_mask [0:255], exp_ball [0:255];
    reg [7:0]  seed_buf [0:65];
    integer i, cyc;
    reg [23:0] got;

    task feed_keccak;
        input [1:0]  km;
        input [31:0] mlen;
        input [31:0] xlen;
        begin
            @(negedge clk);
            k_mode = km; k_mlen = mlen; k_xlen = xlen; k_start = 1'b1;
            @(posedge clk);
            @(negedge clk); k_start = 1'b0;
            i = 0;
            while (i < mlen) begin
                @(negedge clk);
                if (k_in_r) begin
                    k_in_v = 1'b1; k_in_d = seed_buf[i]; @(posedge clk); i = i + 1;
                end else begin
                    k_in_v = 1'b0; @(posedge clk);
                end
            end
            @(negedge clk); k_in_v = 1'b0;
        end
    endtask

    task run_samp;
        input [1:0] sm;
        input [5:0] slot;
        begin
            @(negedge clk);
            s_mode = sm; s_dst = slot; s_start = 1'b1;
            @(posedge clk);
            @(negedge clk); s_start = 1'b0;
            cyc = 0;
            while (!s_done) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (cyc > 20000) begin
                    $display("FAIL tb_sampler timeout on mode %0d", sm);
                    $fatal(1);
                end
            end
            // Abort XOF sponge
            @(negedge clk); k_abort = 1'b1;
            @(posedge clk);
            @(negedge clk); k_abort = 1'b0;
        end
    endtask

    task read_slot;
        input  [5:0]  slot;
        input  [7:0]  idx;
        output [23:0] val;
        begin
            @(negedge clk);
            host_en = 1'b1; host_we = 1'b0; host_addr = {slot, idx};
            @(posedge clk);
            #1;
            val = pa_dout;
        end
    endtask

    initial begin
        $readmemh("tb/vectors/samp_rho.hex",     v_rho);
        $readmemh("tb/vectors/samp_rhop.hex",    v_rhop);
        $readmemh("tb/vectors/samp_rhopp.hex",   v_rhopp);
        $readmemh("tb/vectors/samp_ctilde.hex",  v_ctilde);
        $readmemh("tb/vectors/samp_rej_ntt.hex", exp_ntt);
        $readmemh("tb/vectors/samp_rej_eta.hex", exp_eta);
        $readmemh("tb/vectors/samp_mask.hex",    exp_mask);
        $readmemh("tb/vectors/samp_ball.hex",    exp_ball);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        // 1. RejNTTPoly(rho, s=3, r=5)
        for (i = 0; i < 32; i = i + 1) seed_buf[i] = v_rho[i];
        seed_buf[32] = 8'd3; seed_buf[33] = 8'd5;
        feed_keccak(2'd2, 32'd34, 32'hFFFF_FFFF);
        run_samp(2'd0, 6'd0);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd0, i[7:0], got);
            if (got !== exp_ntt[i]) begin
                $display("FAIL RejNTTPoly[%0d]: got=%0d exp=%0d", i, got, exp_ntt[i]);
                $fatal(1);
            end
        end

        // 2. RejBoundedPoly(rho_p, nonce=11)
        for (i = 0; i < 64; i = i + 1) seed_buf[i] = v_rhop[i];
        seed_buf[64] = 8'd11; seed_buf[65] = 8'd0;
        feed_keccak(2'd3, 32'd66, 32'hFFFF_FFFF);
        run_samp(2'd1, 6'd1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd1, i[7:0], got);
            if (got !== exp_eta[i]) begin
                $display("FAIL RejBoundedPoly[%0d]: got=%0d exp=%0d", i, got, exp_eta[i]);
                $fatal(1);
            end
        end

        // 3. ExpandMask(rho_pp, kappa=14)
        for (i = 0; i < 64; i = i + 1) seed_buf[i] = v_rhopp[i];
        seed_buf[64] = 8'd14; seed_buf[65] = 8'd0;
        feed_keccak(2'd3, 32'd66, 32'd640);
        run_samp(2'd2, 6'd2);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd2, i[7:0], got);
            if (got !== exp_mask[i]) begin
                $display("FAIL ExpandMask[%0d]: got=%0d exp=%0d", i, got, exp_mask[i]);
                $fatal(1);
            end
        end

        // 4. SampleInBall(c_tilde)
        for (i = 0; i < 64; i = i + 1) seed_buf[i] = v_ctilde[i];
        feed_keccak(2'd3, 32'd64, 32'hFFFF_FFFF);
        run_samp(2'd3, 6'd3);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd3, i[7:0], got);
            if (got !== exp_ball[i]) begin
                $display("FAIL SampleInBall[%0d]: got=%0d exp=%0d", i, got, exp_ball[i]);
                $fatal(1);
            end
        end

        $display("PASS tb_sampler: RejNTTPoly, RejBoundedPoly(eta=2), ExpandMask & SampleInBall exact!");
        $finish;
    end
endmodule
`default_nettype wire
