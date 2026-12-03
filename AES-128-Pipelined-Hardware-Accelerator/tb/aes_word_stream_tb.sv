`timescale 1ns/1ps
module aes_word_stream_tb;
    reg clk=0;
    always #5 clk=~clk;
    reg resetn=0, in_valid=0, in_is_key=0, out_ready=0;
    reg [31:0] in_data=0;
    wire in_ready,out_valid,idle;
    wire [31:0] out_data;
    aes_word_stream_top dut(.aclk(clk),.aresetn(resetn),.in_data(in_data),.in_valid(in_valid),
        .in_is_key(in_is_key),.in_ready(in_ready),.out_data(out_data),.out_valid(out_valid),.out_ready(out_ready),.idle(idle));
    integer checked=0;
    reg held=0;
    reg [31:0] previous;
    always @(posedge clk) begin
        if (!resetn) held=0;
        else begin
            if (held && (!out_valid || out_data !== previous)) $fatal(1,"Narrow output changed during stall");
            held=out_valid && !out_ready; previous=out_data;
        end
    end
    task automatic word_in(input [31:0] value,input bit is_key);
        begin
            @(negedge clk); in_valid=1; in_data=value; in_is_key=is_key;
            @(posedge clk); while (!in_ready) @(posedge clk);
        end
    endtask
    task automatic frame_in(input [127:0] value,input bit is_key);
        integer i;
        begin
            for (i=3;i>=0;i=i-1) word_in(value[i*32 +: 32],is_key);
            @(negedge clk); in_valid=0;
        end
    endtask
    task automatic frame_out(input [127:0] value);
        integer i;
        begin
            for (i=3;i>=0;i=i-1) begin
                @(negedge clk); out_ready=0;
                repeat (i+2) @(negedge clk);
                out_ready=1;
                @(posedge clk); while (!out_valid) @(posedge clk);
                if (out_data !== value[i*32 +:32]) $fatal(1,"Narrow ciphertext word mismatch");
            end
            @(negedge clk); out_ready=0; checked=checked+1;
        end
    endtask
    initial begin
        repeat (4) @(negedge clk); resetn=1;
        frame_in(128'h2b7e151628aed2a6abf7158809cf4f3c,1);
        frame_in(128'h3243f6a8885a308d313198a2e0370734,0);
        // Queue new key/plaintext before consuming previous ciphertext.
        frame_in(128'h000102030405060708090a0b0c0d0e0f,1);
        frame_in(128'h00112233445566778899aabbccddeeff,0);
        frame_out(128'h3925841d02dc09fbdc118597196a0b32);
        frame_out(128'h69c4e0d86a7b0430d8cdb78070b4c55a);
        while (!idle) @(negedge clk);
        // Reset a partial key frame. The default post-reset key is zero.
        word_in(32'hdeadbeef,1);
        word_in(32'h12345678,1);
        @(negedge clk); in_valid=0; resetn=0;
        repeat (4) @(negedge clk); resetn=1;
        frame_in(128'h0,0);
        frame_out(128'h66e94bd4ef8a2c3b884cfa59ca342b2e);
        while (!idle) @(negedge clk);
        if (checked != 3) $fatal(1,"Narrow coverage mismatch");
        $display("PASS aes_word_stream_tb: 3 ciphertext blocks, 12 words, rekey, stalls, partial-frame reset");
        $finish;
    end
    initial begin #100000; $fatal(1,"Narrow timeout"); end
endmodule
