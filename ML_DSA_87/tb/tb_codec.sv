`timescale 1ns/1ps
`default_nettype none
module tb_codec;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [3:0]  mode = 4'd0;
    reg  [5:0]  poly_slot = 6'd0;
    reg  [13:0] byte_base = 14'd0;
    wire        busy, done, hint_err;

    reg         hp_en = 1'b0, hp_we = 1'b0;
    reg  [13:0] hp_addr = 14'd0;
    reg  [23:0] hp_din = 24'd0;
    reg         hb_en = 1'b0, hb_we = 1'b0;
    reg  [13:0] hb_addr = 14'd0;
    reg  [7:0]  hb_din = 8'd0;

    wire        p_en, p_we, b_en, b_we;
    wire [13:0] p_addr, b_addr;
    wire [23:0] p_din, p_dout;
    wire [7:0]  b_din, b_dout;

    always #5 clk = ~clk;

    dp_bram_sync #(.DEPTH(16384), .ADDR_W(14), .DATA_W(24)) u_pmem (
        .clk(clk),
        .en_a(busy ? p_en : hp_en),
        .we_a(busy ? p_we : hp_we),
        .addr_a(busy ? p_addr : hp_addr),
        .din_a(busy ? p_din : hp_din),
        .dout_a(p_dout),
        .en_b(1'b0), .we_b(1'b0), .addr_b(14'd0), .din_b(24'd0), .dout_b()
    );

    dp_bram_sync #(.DEPTH(16384), .ADDR_W(14), .DATA_W(8)) u_bmem (
        .clk(clk),
        .en_a(busy ? b_en : hb_en),
        .we_a(busy ? b_we : hb_we),
        .addr_a(busy ? b_addr : hb_addr),
        .din_a(busy ? b_din : hb_din),
        .dout_a(b_dout),
        .en_b(1'b0), .we_b(1'b0), .addr_b(14'd0), .din_b(8'd0), .dout_b()
    );

    mldsa_codec dut (
        .clk(clk), .rst_n(rst_n), .start(start), .mode(mode),
        .poly_slot(poly_slot), .byte_base(byte_base),
        .busy(busy), .done(done), .hint_err(hint_err),
        .p_en(p_en), .p_we(p_we), .p_addr(p_addr), .p_din(p_din), .p_dout(p_dout),
        .b_en(b_en), .b_we(b_we), .b_addr(b_addr), .b_din(b_din), .b_dout(b_dout)
    );

    reg [23:0] p_t1 [0:255], p_t0 [0:255], p_eta [0:255], p_w1 [0:255], p_z [0:255];
    reg [23:0] p_h  [0:2047];
    reg [7:0]  b_t1 [0:319], b_t0 [0:415], b_eta [0:95], b_w1 [0:127], b_z [0:639], b_h [0:82];
    integer i, k, cyc;
    reg [23:0] got_p;
    reg [7:0]  got_b;

    task wr_p; input [5:0] s; input [7:0] idx; input [23:0] v; begin
        @(negedge clk); hp_en=1; hp_we=1; hp_addr={s, idx}; hp_din=v; @(posedge clk);
    end endtask
    task rd_p; input [5:0] s; input [7:0] idx; output [23:0] v; begin
        @(negedge clk); hp_en=1; hp_we=0; hp_addr={s, idx}; @(posedge clk); #1; v=p_dout;
    end endtask
    task wr_b; input [13:0] a; input [7:0] v; begin
        @(negedge clk); hb_en=1; hb_we=1; hb_addr=a; hb_din=v; @(posedge clk);
    end endtask
    task rd_b; input [13:0] a; output [7:0] v; begin
        @(negedge clk); hb_en=1; hb_we=0; hb_addr=a; @(posedge clk); #1; v=b_dout;
    end endtask

    task run_codec; input [3:0] m; input [5:0] s; input [13:0] base; begin
        @(negedge clk); hp_en=0; hp_we=0; hb_en=0; hb_we=0;
        mode=m; poly_slot=s; byte_base=base; start=1;
        @(posedge clk);
        @(negedge clk); start=0;
        cyc = 0;
        while (!done) begin
            @(posedge clk);
            cyc = cyc + 1;
            if (cyc > 20000) begin $display("FAIL tb_codec timeout mode %0d", m); $fatal(1); end
        end
    end endtask

    initial begin
        $readmemh("tb/vectors/codec_t1_p.hex",  p_t1);
        $readmemh("tb/vectors/codec_t1_b.hex",  b_t1);
        $readmemh("tb/vectors/codec_t0_p.hex",  p_t0);
        $readmemh("tb/vectors/codec_t0_b.hex",  b_t0);
        $readmemh("tb/vectors/codec_eta_p.hex", p_eta);
        $readmemh("tb/vectors/codec_eta_b.hex", b_eta);
        $readmemh("tb/vectors/codec_w1_p.hex",  p_w1);
        $readmemh("tb/vectors/codec_w1_b.hex",  b_w1);
        $readmemh("tb/vectors/codec_z_p.hex",   p_z);
        $readmemh("tb/vectors/codec_z_b.hex",   b_z);
        $readmemh("tb/vectors/codec_h_p.hex",   p_h);
        $readmemh("tb/vectors/codec_h_b.hex",   b_h);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        for (i = 0; i < 256; i = i + 1) begin
            wr_p(6'd0, i[7:0], p_t1[i]);
            wr_p(6'd1, i[7:0], p_t0[i]);
            wr_p(6'd2, i[7:0], p_eta[i]);
            wr_p(6'd3, i[7:0], p_w1[i]);
            wr_p(6'd4, i[7:0], p_z[i]);
        end

        // 1. T1 pack & unpack
        run_codec(4'd0, 6'd0, 14'd0);
        for (i = 0; i < 320; i = i + 1) begin
            rd_b(i[13:0], got_b);
            if (got_b !== b_t1[i]) begin $display("FAIL PACK_T1[%0d]", i); $fatal(1); end
        end
        run_codec(4'd1, 6'd10, 14'd0);
        for (i = 0; i < 256; i = i + 1) begin
            rd_p(6'd10, i[7:0], got_p);
            if (got_p !== p_t1[i]) begin $display("FAIL UNPACK_T1[%0d]", i); $fatal(1); end
        end

        // 2. T0 pack & unpack
        run_codec(4'd2, 6'd1, 14'd500);
        for (i = 0; i < 416; i = i + 1) begin
            rd_b(14'd500 + i[13:0], got_b);
            if (got_b !== b_t0[i]) begin $display("FAIL PACK_T0[%0d]", i); $fatal(1); end
        end
        run_codec(4'd3, 6'd11, 14'd500);
        for (i = 0; i < 256; i = i + 1) begin
            rd_p(6'd11, i[7:0], got_p);
            if (got_p !== p_t0[i]) begin $display("FAIL UNPACK_T0[%0d]", i); $fatal(1); end
        end

        // 3. ETA pack & unpack
        run_codec(4'd4, 6'd2, 14'd1000);
        for (i = 0; i < 96; i = i + 1) begin
            rd_b(14'd1000 + i[13:0], got_b);
            if (got_b !== b_eta[i]) begin $display("FAIL PACK_ETA[%0d]", i); $fatal(1); end
        end
        run_codec(4'd5, 6'd12, 14'd1000);
        for (i = 0; i < 256; i = i + 1) begin
            rd_p(6'd12, i[7:0], got_p);
            if (got_p !== p_eta[i]) begin $display("FAIL UNPACK_ETA[%0d]", i); $fatal(1); end
        end

        // 4. W1 pack
        run_codec(4'd6, 6'd3, 14'd1200);
        for (i = 0; i < 128; i = i + 1) begin
            rd_b(14'd1200 + i[13:0], got_b);
            if (got_b !== b_w1[i]) begin $display("FAIL PACK_W1[%0d]", i); $fatal(1); end
        end

        // 5. Z pack & unpack
        run_codec(4'd7, 6'd4, 14'd2000);
        for (i = 0; i < 640; i = i + 1) begin
            rd_b(14'd2000 + i[13:0], got_b);
            if (got_b !== b_z[i]) begin $display("FAIL PACK_Z[%0d]", i); $fatal(1); end
        end
        run_codec(4'd8, 6'd14, 14'd2000);
        for (i = 0; i < 256; i = i + 1) begin
            rd_p(6'd14, i[7:0], got_p);
            if (got_p !== p_z[i]) begin $display("FAIL UNPACK_Z[%0d]", i); $fatal(1); end
        end

        // 6. Hint pack (slots 20..27 -> bytes 3000..3082) & unpack (slots 30..37)
        for (k = 0; k < 8; k = k + 1)
            for (i = 0; i < 256; i = i + 1)
                wr_p(6'd20 + k[5:0], i[7:0], p_h[k*256 + i]);
        run_codec(4'd9, 6'd20, 14'd3000);
        for (i = 0; i < 83; i = i + 1) begin
            rd_b(14'd3000 + i[13:0], got_b);
            if (got_b !== b_h[i]) begin $display("FAIL PACK_HINT[%0d]: got=%0d exp=%0d", i, got_b, b_h[i]); $fatal(1); end
        end
        run_codec(4'd10, 6'd30, 14'd3000);
        if (hint_err !== 1'b0) begin $display("FAIL UNPACK_HINT unexpected hint_err"); $fatal(1); end
        for (k = 0; k < 8; k = k + 1)
            for (i = 0; i < 256; i = i + 1) begin
                rd_p(6'd30 + k[5:0], i[7:0], got_p);
                if (got_p !== p_h[k*256 + i]) begin
                    $display("FAIL UNPACK_HINT[%0d][%0d]", k, i); $fatal(1);
                end
            end

        // 7. Strict HintBitUnpack negative tests: nonzero padding byte & non-monotonic index
        wr_b(14'd3070, 8'hAA); // nonzero padding byte
        run_codec(4'd10, 6'd30, 14'd3000);
        if (hint_err !== 1'b1) begin $display("FAIL UNPACK_HINT did not reject nonzero pad"); $fatal(1); end

        wr_b(14'd3070, 8'h00);
        wr_b(14'd3001, b_h[0]); // duplicate index in poly 0
        run_codec(4'd10, 6'd30, 14'd3000);
        if (hint_err !== 1'b1) begin $display("FAIL UNPACK_HINT did not reject non-monotonic idx"); $fatal(1); end

        $display("PASS tb_codec: All 11 pack/unpack modes + strict FIPS 204 HintBitUnpack checks exact!");
        $finish;
    end
endmodule
`default_nettype wire
