`timescale 1ns/1ps
`default_nettype none
module tb_keccak;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         abort = 1'b0;
    reg         start = 1'b0;
    reg  [1:0]  mode = 2'd0;
    reg  [31:0] msg_len = 32'd0, xof_len = 32'd0;
    wire        start_ready, busy, in_ready, out_valid, done;
    reg         in_valid = 1'b0, out_ready = 1'b0;
    reg  [7:0]  in_data = 8'd0;
    wire [7:0]  out_data;

    always #5 clk = ~clk;

    keccak_sponge dut (
        .clk(clk), .rst_n(rst_n), .abort(abort), .start(start),
        .mode(mode), .msg_len(msg_len), .xof_len(xof_len),
        .start_ready(start_ready), .busy(busy),
        .in_valid(in_valid), .in_data(in_data), .in_ready(in_ready),
        .out_valid(out_valid), .out_data(out_data), .out_ready(out_ready),
        .done(done)
    );

    reg [7:0] in128  [0:199];
    reg [7:0] out128 [0:255];
    reg [7:0] in256  [0:179];
    reg [7:0] out256 [0:255];
    integer i;

    initial begin
        $readmemh("tb/vectors/keccak_in128.hex",  in128);
        $readmemh("tb/vectors/keccak_out128.hex", out128);
        $readmemh("tb/vectors/keccak_in256.hex",  in256);
        $readmemh("tb/vectors/keccak_out256.hex", out256);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // 1. SHAKE128 (200B -> 256B)
        @(negedge clk);
        mode = 2'd2; msg_len = 32'd200; xof_len = 32'd256; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;

        i = 0;
        while (i < 200) begin
            @(negedge clk);
            if (in_ready) begin
                in_valid = 1'b1;
                in_data  = in128[i];
                @(posedge clk);
                i = i + 1;
            end else begin
                in_valid = 1'b0;
                @(posedge clk);
            end
        end
        @(negedge clk); in_valid = 1'b0;

        i = 0;
        while (i < 256) begin
            @(negedge clk);
            out_ready = 1'b1;
            #1;
            if (out_valid) begin
                if (out_data !== out128[i]) begin
                    $display("FAIL SHAKE128 byte %0d: got=%02x exp=%02x", i, out_data, out128[i]);
                    $fatal(1);
                end
                @(posedge clk);
                i = i + 1;
            end else begin
                @(posedge clk);
            end
        end
        @(negedge clk); out_ready = 1'b0;
        @(posedge clk);
        if (busy) begin
            $display("FAIL SHAKE128 still busy after 256B squeeze");
            $fatal(1);
        end

        // 2. SHAKE256 (180B -> 256B)
        @(negedge clk);
        mode = 2'd3; msg_len = 32'd180; xof_len = 32'd256; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;

        i = 0;
        while (i < 180) begin
            @(negedge clk);
            if (in_ready) begin
                in_valid = 1'b1;
                in_data  = in256[i];
                @(posedge clk);
                i = i + 1;
            end else begin
                in_valid = 1'b0;
                @(posedge clk);
            end
        end
        @(negedge clk); in_valid = 1'b0;

        i = 0;
        while (i < 256) begin
            @(negedge clk);
            out_ready = 1'b1;
            #1;
            if (out_valid) begin
                if (out_data !== out256[i]) begin
                    $display("FAIL SHAKE256 byte %0d: got=%02x exp=%02x", i, out_data, out256[i]);
                    $fatal(1);
                end
                @(posedge clk);
                i = i + 1;
            end else begin
                @(posedge clk);
            end
        end
        @(negedge clk); out_ready = 1'b0;
        @(posedge clk);

        // 3. Infinite XOF streaming + synchronous abort zeroize
        @(negedge clk);
        mode = 2'd2; msg_len = 32'd200; xof_len = 32'hFFFF_FFFF; start = 1'b1;
        @(posedge clk);
        @(negedge clk); start = 1'b0;
        i = 0;
        while (i < 200) begin
            @(negedge clk);
            if (in_ready) begin
                in_valid = 1'b1; in_data = in128[i]; @(posedge clk); i = i + 1;
            end else begin
                in_valid = 1'b0; @(posedge clk);
            end
        end
        @(negedge clk); in_valid = 1'b0;
        i = 0;
        while (i < 10) begin
            @(negedge clk); out_ready = 1'b1; #1;
            if (out_valid) begin
                if (out_data !== out128[i]) begin
                    $display("FAIL XOF-inf byte %0d", i);
                    $fatal(1);
                end
                @(posedge clk); i = i + 1;
            end else @(posedge clk);
        end
        @(negedge clk); out_ready = 1'b0; abort = 1'b1;
        @(posedge clk);
        @(negedge clk); abort = 1'b0;
        #1;
        if (busy || !start_ready) begin
            $display("FAIL abort did not return keccak_sponge to IDLE");
            $fatal(1);
        end

        $display("PASS tb_keccak: SHAKE128 (200B->256B), SHAKE256 (180B->256B) & infinite XOF abort OK!");
        $finish;
    end
endmodule
`default_nettype wire
