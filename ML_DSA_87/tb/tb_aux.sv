`timescale 1ns/1ps
`default_nettype none
module tb_aux;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [2:0]  mode = 3'd0;
    reg  [5:0]  sa = 6'd0, sb = 6'd0, da = 6'd0, db = 6'd0;
    reg  [22:0] bound = 23'd0;
    reg         clr = 1'b0;
    wire        busy, done, norm_fail;
    wire [10:0] hint_count;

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

    mldsa_aux dut (
        .clk(clk), .rst_n(rst_n), .start(start), .mode(mode),
        .src_a_slot(sa), .src_b_slot(sb), .dst_a_slot(da), .dst_b_slot(db),
        .norm_bound(bound), .clear_flags(clr),
        .busy(busy), .done(done), .norm_fail(norm_fail), .hint_count(hint_count),
        .pa_en(pa_en), .pa_we(pa_we), .pa_addr(pa_addr), .pa_din(pa_din), .pa_dout(pa_dout),
        .pb_en(pb_en), .pb_we(pb_we), .pb_addr(pb_addr), .pb_din(pb_din), .pb_dout(pb_dout)
    );

    reg [23:0] vr [0:255], vz [0:255], exp_r1 [0:255], exp_r0 [0:255];
    reg [23:0] exp_dec [0:255], exp_mh [0:255], exp_uh [0:255];
    integer i, exp_hcnt, cyc;
    reg [23:0] got;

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

    task run_aux;
        input [2:0]  m;
        input [5:0]  s_a, s_b, d_a, d_b;
        input [22:0] bnd;
        input        cflag;
        begin
            @(negedge clk);
            host_en = 1'b0; host_we = 1'b0;
            mode = m; sa = s_a; sb = s_b; da = d_a; db = d_b;
            bound = bnd; clr = cflag; start = 1'b1;
            @(posedge clk);
            @(negedge clk); start = 1'b0; clr = 1'b0;
            cyc = 0;
            while (!done) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (cyc > 5000) begin
                    $display("FAIL tb_aux timeout on mode %0d", m);
                    $fatal(1);
                end
            end
        end
    endtask

    initial begin
        $readmemh("tb/vectors/aux_r.hex",      vr);
        $readmemh("tb/vectors/aux_z.hex",      vz);
        $readmemh("tb/vectors/aux_p2r_r1.hex", exp_r1);
        $readmemh("tb/vectors/aux_p2r_r0.hex", exp_r0);
        $readmemh("tb/vectors/aux_dec_r1.hex", exp_dec);
        $readmemh("tb/vectors/aux_mh.hex",     exp_mh);
        $readmemh("tb/vectors/aux_uh.hex",     exp_uh);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        exp_hcnt = 0;
        for (i = 0; i < 256; i = i + 1) begin
            load_slot(6'd0, vr[i], i[7:0]);
            load_slot(6'd1, vz[i], i[7:0]);
            if (exp_mh[i] != 24'd0) exp_hcnt = exp_hcnt + 1;
        end

        // 1. Power2Round: slot 0 -> (slot 2 = r1, slot 3 = r0 mod q)
        run_aux(3'd0, 6'd0, 6'd0, 6'd2, 6'd3, 23'd0, 1'b1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd2, i[7:0], got);
            if (got !== exp_r1[i]) begin
                $display("FAIL Power2Round r1[%0d]: got=%0d exp=%0d", i, got, exp_r1[i]);
                $fatal(1);
            end
            read_slot(6'd3, i[7:0], got);
            if (got !== exp_r0[i]) begin
                $display("FAIL Power2Round r0[%0d]: got=%0d exp=%0d", i, got, exp_r0[i]);
                $fatal(1);
            end
        end

        // 2. Decompose HighBits: slot 0 -> slot 4
        run_aux(3'd1, 6'd0, 6'd0, 6'd4, 6'd0, 23'd0, 1'b1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd4, i[7:0], got);
            if (got !== exp_dec[i]) begin
                $display("FAIL Decompose r1[%0d]: got=%0d exp=%0d", i, got, exp_dec[i]);
                $fatal(1);
            end
        end

        // 3. MakeHint(z=slot1, r=slot0) -> slot 5 + hint_count
        run_aux(3'd4, 6'd1, 6'd0, 6'd5, 6'd0, 23'd0, 1'b1);
        if (hint_count !== exp_hcnt[10:0]) begin
            $display("FAIL MakeHint count: got=%0d exp=%0d", hint_count, exp_hcnt);
            $fatal(1);
        end
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd5, i[7:0], got);
            if (got !== exp_mh[i]) begin
                $display("FAIL MakeHint[%0d]: got=%0d exp=%0d", i, got, exp_mh[i]);
                $fatal(1);
            end
        end

        // 4. UseHint(h=slot5, r=slot0) -> slot 6
        run_aux(3'd5, 6'd5, 6'd0, 6'd6, 6'd0, 23'd0, 1'b1);
        for (i = 0; i < 256; i = i + 1) begin
            read_slot(6'd6, i[7:0], got);
            if (got !== exp_uh[i]) begin
                $display("FAIL UseHint[%0d]: got=%0d exp=%0d", i, got, exp_uh[i]);
                $fatal(1);
            end
        end

        // 5. NormCheck: vz is within [-200000, 200000] -> bound=200001 PASS, bound=10000 FAIL
        run_aux(3'd3, 6'd1, 6'd0, 6'd0, 6'd0, 23'd200001, 1'b1);
        if (norm_fail !== 1'b0) begin
            $display("FAIL NormCheck expected PASS (0), got 1");
            $fatal(1);
        end
        run_aux(3'd3, 6'd1, 6'd0, 6'd0, 6'd0, 23'd10000, 1'b1);
        if (norm_fail !== 1'b1) begin
            $display("FAIL NormCheck expected FAIL (1), got 0");
            $fatal(1);
        end

        // 6. Decompose r0 norm check: vr[4]=261888 has r0=261888 -> bound=261889 PASS, bound=261888 FAIL
        run_aux(3'd2, 6'd0, 6'd0, 6'd0, 6'd0, 23'd261889, 1'b1);
        if (norm_fail !== 1'b0) begin
            $display("FAIL Decompose r0 norm expected PASS, got 1");
            $fatal(1);
        end
        run_aux(3'd2, 6'd0, 6'd0, 6'd0, 6'd0, 23'd261888, 1'b1);
        if (norm_fail !== 1'b1) begin
            $display("FAIL Decompose r0 norm expected FAIL, got 0");
            $fatal(1);
        end

        $display("PASS tb_aux: Power2Round, Decompose, MakeHint (cnt=%0d), UseHint & NormCheck exact!", hint_count);
        $finish;
    end
endmodule
`default_nettype wire
