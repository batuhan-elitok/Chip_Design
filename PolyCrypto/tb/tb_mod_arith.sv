`timescale 1ns/1ps
module tb_mod_arith;
    reg clk=0;
    always #5 clk=~clk;
    reg rst_n=0, in_valid=0;
    reg [1:0] op=0;
    reg [11:0] a=0,b=0;
    wire v_ref,e_ref,v_bar,e_bar;
    wire [11:0] r_ref,r_bar;
    mod_arith #(.REDUCE_IMPL(0)) ref_dut(clk,rst_n,in_valid,op,a,b,v_ref,e_ref,r_ref);
    mod_arith #(.REDUCE_IMPL(1)) bar_dut(clk,rst_n,in_valid,op,a,b,v_bar,e_bar,r_bar);
    reg [2:0] vpipe=0, epipe=0;
    integer rpipe[0:2];
    integer ai,bi,expected,checked=0,errors=0, i,j;
    reg [31:0] rng=32'h3329abc1;
    reg [11:0] ra,rb;
    reg [1:0] rop;

    task drive;
        input valid;
        input [1:0] operation;
        input [11:0] aa,bb;
        begin
            @(negedge clk);
            in_valid=valid; op=operation; a=aa; b=bb;
        end
    endtask
    task random_next;
        begin rng = rng*32'd1664525 + 32'd1013904223; end
    endtask

    always @(posedge clk) begin
        if (!rst_n) begin
            vpipe=0; epipe=0;
            rpipe[0]=0; rpipe[1]=0; rpipe[2]=0;
        end else begin
            ai=a; bi=b;
            expected=0;
            if (in_valid && ai<3329 && bi<3329 && op!=3) begin
                case(op)
                    0: expected=(ai+bi)%3329;
                    1: expected=(ai-bi+3329)%3329;
                    2: expected=(ai*bi)%3329;
                endcase
            end
            vpipe={vpipe[1:0],in_valid};
            epipe={epipe[1:0],(in_valid && (ai>=3329 || bi>=3329 || op==3))};
            rpipe[2]=rpipe[1]; rpipe[1]=rpipe[0]; rpipe[0]=expected;
        end
        #1;
        if (v_ref !== vpipe[2] || v_bar !== vpipe[2] ||
            e_ref !== epipe[2] || e_bar !== epipe[2] ||
            r_ref !== rpipe[2][11:0] || r_bar !== rpipe[2][11:0]) begin
            $display("FAIL t=%0t expected v=%b e=%b r=%0d ref=%b/%b/%0d bar=%b/%b/%0d",$time,vpipe[2],epipe[2],rpipe[2],v_ref,e_ref,r_ref,v_bar,e_bar,r_bar);
            $fatal(1,"Mismatch");
        end
        if (vpipe[2]) begin checked=checked+1; if(epipe[2]) errors=errors+1; end
    end
    initial begin
        repeat(2) @(negedge clk);
        rst_n=1;
        // Boundary cases, mixed operations, invalid operands and bubble.
        drive(1,0,3000,500); drive(1,1,0,1); drive(1,2,100,40);
        drive(1,0,3328,3328); drive(1,2,3328,3328);
        drive(1,0,3329,0); drive(1,2,0,4095); drive(1,3,1,2);
        drive(0,3,4095,4095);
        // Every canonical coefficient with useful boundary operands.
        for(i=0;i<3329;i=i+1) begin
            drive(1,0,i,3328); drive(1,1,i,3328); drive(1,2,i,3328);
            drive(1,2,i,0); drive(1,2,i,1);
        end
        // Deterministic mixed stream with bubbles and errors.
        for(i=0;i<12000;i=i+1) begin
            random_next; ra=rng%3329;
            random_next; rb=rng%3329;
            random_next; rop=rng[17:16];
            drive((i%13)!=0,rop,ra,rb);
        end
        if($test$plusargs("EXHAUSTIVE")) begin
            for(i=0;i<3329;i=i+1)
                for(j=0;j<3329;j=j+1) drive(1,2,i,j);
        end
        repeat(4) drive(0,0,0,0);
        // Reset with work in flight; synchronous reset must flush pipeline.
        drive(1,2,12,34);
        @(negedge clk); rst_n=0; in_valid=0;
        repeat(2) @(negedge clk);
        rst_n=1;
        drive(1,2,7,9);
        repeat(4) drive(0,0,0,0);
        @(negedge clk);
        $display("PASS checked=%0d error_responses=%0d (reference and Barrett)",checked,errors);
        $finish;
    end
endmodule
