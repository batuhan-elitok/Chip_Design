`timescale 1ns/1ps
module tb_aes256_core;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst_n    = 1'b0;
    reg         zeroize  = 1'b0;
    reg         start    = 1'b0;
    reg [255:0] key_in   = 256'd0;
    reg [127:0] block_in = 128'd0;

    wire        busy;
    wire        done;
    wire [127:0] block_out;

    aes256_core dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .zeroize  (zeroize),
        .start    (start),
        .key_in   (key_in),
        .block_in (block_in),
        .busy     (busy),
        .done     (done),
        .block_out(block_out)
    );

    integer fd, n, rc, i, cyc;
    reg [255:0] v_key;
    reg [127:0] v_pt, v_exp;

    initial begin
        fd = $fopen("tb/vectors/aes256_core_vectors.txt", "r");
        if (fd == 0) $fatal(1, "Cannot open tb/vectors/aes256_core_vectors.txt");
        rc = $fscanf(fd, "%d", n);
        if (rc != 1 || n < 4) $fatal(1, "Invalid vector count");

        @(negedge clk); rst_n = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;
        @(posedge clk); #1;

        for (i = 0; i < n; i = i + 1) begin
            rc = $fscanf(fd, "%h %h %h", v_key, v_pt, v_exp);
            if (rc != 3) $fatal(1, "Vector parse error at %0d", i);

            @(negedge clk);
            key_in   = v_key;
            block_in = v_pt;
            start    = 1'b1;
            @(posedge clk); #1;
            @(negedge clk);
            start = 1'b0;

            cyc = 1;
            while (!done) begin
                @(posedge clk); #1;
                cyc = cyc + 1;
                if (cyc > 30) $fatal(1, "Timeout on vector %0d", i);
            end
            if (cyc != 15) $fatal(1, "Expected 15-cycle latency on vec %0d, got %0d", i, cyc);
            if (block_out !== v_exp)
                $fatal(1, "Mismatch vec %0d: got %032h exp %032h", i, block_out, v_exp);
            if (busy !== 1'b0) $fatal(1, "busy remained high after done");
            if (dut.state_reg !== 128'd0 || dut.rk_prev !== 128'd0 || dut.rk_curr !== 128'd0)
                $fatal(1, "Internal state/round keys not auto-cleared after completion");
        end
        $fclose(fd);

        // Mid-operation zeroize wipe and clean recovery test (FIPS 197 Appendix C.3)
        @(negedge clk);
        key_in   = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
        block_in = 128'h00112233445566778899aabbccddeeff;
        start    = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); start = 1'b0;
        repeat (6) @(posedge clk);
        @(negedge clk); zeroize = 1'b1;
        @(posedge clk); #1;
        if (busy !== 1'b0 || done !== 1'b0 || block_out !== 128'd0 ||
            dut.state_reg !== 128'd0 || dut.rk_prev !== 128'd0 || dut.rk_curr !== 128'd0)
            $fatal(1, "Zeroize failed to clear aes256_core registers");
        @(negedge clk); zeroize = 1'b0;

        // Confirm recovery encryption matches FIPS 197 C.3
        @(negedge clk); start = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); start = 1'b0;
        cyc = 1;
        while (!done) begin @(posedge clk); #1; cyc = cyc + 1; end
        if (block_out !== 128'h8ea2b7ca516745bfeafc49904b496089)
            $fatal(1, "Post-zeroize recovery mismatch: %032h", block_out);

        $display("PASS tb_aes256_core: %0d FIPS-197/OpenSSL vectors (15 cycles/blk) + zeroize wipe verified", n);
        $finish;
    end

    initial begin #1000000; $fatal(1, "Global timeout in tb_aes256_core"); end
endmodule
