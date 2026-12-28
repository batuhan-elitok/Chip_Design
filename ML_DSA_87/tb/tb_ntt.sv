`timescale 1ns/1ps
`default_nettype none
module tb_ntt;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [2:0]  mode = 3'd0;
    reg  [5:0]  dst_slot = 6'd0, src_a_slot = 6'd0, src_b_slot = 6'd0;
    wire        busy, done;

    // Host BRAM override when core idle
    reg         host_en = 1'b0, host_we = 1'b0;
    reg  [13:0] host_addr = 14'd0;
    reg  [23:0] host_din = 24'd0;

    wire        pa_en, pa_we, pb_en, pb_we;
    wire [13:0] pa_addr, pb_addr;
    wire [23:0] pa_din, pb_din, pa_dout, pb_dout;

    always #5 clk = ~clk;

    dp_bram_sync #(.DEPTH(16384), .ADDR_W(14), .DATA_W(24)) u_pmem (
        .clk(clk),
        .en_a(busy ? pa_en : host_en),
        .we_a(busy ? pa_we : host_we),
        .addr_a(busy ? pa_addr : host_addr),
        .din_a(busy ? pa_din : host_din),
        .dout_a(pa_dout),
        .en_b(busy ? pb_en : 1'b0),
        .we_b(busy ? pb_we : 1'b0),
        .addr_b(pb_addr),
        .din_b(pb_din),
        .dout_b(pb_dout)
    );

    mldsa_ntt_core dut (
        .clk(clk), .rst_n(rst_n), .start(start), .mode(mode),
        .dst_slot(dst_slot), .src_a_slot(src_a_slot), .src_b_slot(src_b_slot),
        .busy(busy), .done(done),
        .pa_en(pa_en), .pa_we(pa_we), .pa_addr(pa_addr), .pa_din(pa_din), .pa_dout(pa_dout),
        .pb_en(pb_en), .pb_we(pb_we), .pb_addr(pb_addr), .pb_din(pb_din), .pb_dout(pb_dout)
    );

    reg [23:0] va [0:255], vb [0:255], vc [0:255], vt1 [0:255];
    reg [23:0] exp_fwd [0:255], exp_pw [0:255], exp_mac [0:255];
    reg [23:0] exp_add [0:255], exp_sub [0:255], exp_shd [0:255], exp_neg [0:255];
    integer i, cyc;

    task load_slot;
        input [5:0] slot;
        input [23:0] val;
        input [7:0] idx;
        begin
            @(negedge clk);
            host_en = 1'b1; host_we = 1'b1; host_addr = {slot, idx}; host_din = val;
            @(posedge clk);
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

    task run_op;
        input [2:0] op;
        input [5:0] d, sa, sb;
        begin
            @(negedge clk);
            host_en = 1'b0; host_we = 1'b0;
            mode = op; dst_slot = d; src_a_slot = sa; src_b_slot = sb;
            start = 1'b1;
            @(posedge clk);
            @(negedge clk); start = 1'b0;
            cyc = 0;
            while (!done) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (cyc > 20000) begin
                    $display("FAIL tb_ntt timeout on mode %0d", op);
                    $fatal(1);
                end
            end
        end
    endtask

    reg [23:0] got;

    initial begin
        $readmemh("tb/vectors/ntt_a.hex",      va);
        $readmemh("tb/vectors/ntt_b.hex",      vb);
        $readmemh("tb/vectors/ntt_c.hex",      vc);
        $readmemh("tb/vectors/ntt_t1.hex",     vt1);
        $readmemh("tb/vectors/ntt_a_fwd.hex",  exp_fwd);
        $readmemh("tb/vectors/ntt_pw_mul.hex", exp_pw);
        $readmemh("tb/vectors/ntt_pw_mac.hex", exp_mac);
        $readmemh("tb/vectors/ntt_add.hex",    exp_add);
        $readmemh("tb/vectors/ntt_sub.hex",    exp_sub);
        $readmemh("tb/vectors/ntt_shd.hex",    exp_shd);
        $readmemh("tb/vectors/ntt_neg.hex",    exp_neg);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        for (i = 0; i < 256; i = i + 1) begin
            load_slot(6'd0, va[i],  i[7:0]);
            load_slot(6'd1, vb[i],  i[7:0]);
            load_slot(6'd2, vc[i],  i[7:0]);
            load_slot(6'd3, vt1[i], i[7:0]);
            load_slot(6'd4, va[i],  i[7:0]);
        end

        // 1. Forward NTT on slot 4
        run_op(3'd0, 6'd4, 6'd0, 6'd0);
        $display("  NTT cycles: %0d", cyc);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd4, i[7:0], got);
            if (got !== exp_fwd[i]) begin
                $display("FAIL NTT[%0d]: got=%0d exp=%0d", i, got, exp_fwd[i]);
                $fatal(1);
            end
        end

        // 2. Inverse NTT on slot 4 -> must equal original va
        run_op(3'd1, 6'd4, 6'd0, 6'd0);
        $display("  INTT cycles: %0d", cyc);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd4, i[7:0], got);
            if (got !== va[i]) begin
                $display("FAIL INTT[%0d]: got=%0d exp=%0d", i, got, va[i]);
                $fatal(1);
            end
        end

        // 3. PW_MUL: slot 5 = slot 0 * slot 1
        run_op(3'd2, 6'd5, 6'd0, 6'd1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd5, i[7:0], got);
            if (got !== exp_pw[i]) begin
                $display("FAIL PW_MUL[%0d]: got=%0d exp=%0d", i, got, exp_pw[i]);
                $fatal(1);
            end
        end

        // 4. PW_MAC: slot 2 += slot 0 * slot 1
        run_op(3'd3, 6'd2, 6'd0, 6'd1);
        $display("  PW_MAC cycles: %0d", cyc);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd2, i[7:0], got);
            if (got !== exp_mac[i]) begin
                $display("FAIL PW_MAC[%0d]: got=%0d exp=%0d", i, got, exp_mac[i]);
                $fatal(1);
            end
        end

        // 5. ADD: slot 6 = slot 0 + slot 1
        run_op(3'd4, 6'd6, 6'd0, 6'd1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd6, i[7:0], got);
            if (got !== exp_add[i]) begin
                $display("FAIL ADD[%0d]: got=%0d exp=%0d", i, got, exp_add[i]);
                $fatal(1);
            end
        end

        // 6. SUB: slot 7 = slot 0 - slot 1
        run_op(3'd5, 6'd7, 6'd0, 6'd1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd7, i[7:0], got);
            if (got !== exp_sub[i]) begin
                $display("FAIL SUB[%0d]: got=%0d exp=%0d", i, got, exp_sub[i]);
                $fatal(1);
            end
        end

        // 7. SHIFT_D: slot 8 = slot 3 << 13
        run_op(3'd6, 6'd8, 6'd3, 6'd0);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd8, i[7:0], got);
            if (got !== exp_shd[i]) begin
                $display("FAIL SHIFT_D[%0d]: got=%0d exp=%0d", i, got, exp_shd[i]);
                $fatal(1);
            end
        end

        // 8. NEG: slot 9 = -slot 0
        run_op(3'd7, 6'd9, 6'd0, 6'd0);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd9, i[7:0], got);
            if (got !== exp_neg[i]) begin
                $display("FAIL NEG[%0d]: got=%0d exp=%0d", i, got, exp_neg[i]);
                $fatal(1);
            end
        end

        $display("PASS tb_ntt: All 8 modes (NTT, INTT, PW_MUL, PW_MAC, ADD, SUB, SHIFT_D, NEG) exact!");
        $finish;
    end
endmodule
`default_nettype wire
