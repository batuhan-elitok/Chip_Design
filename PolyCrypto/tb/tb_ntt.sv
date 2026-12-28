`timescale 1ns/1ps
module tb_ntt;
    reg clk=0; always #5 clk=~clk;
    reg rst_n=0,load_valid=0,start=0,inverse=0,out_ready=0;
    reg [11:0] load_data=0;
    wire [3:0] lr,sr,busy,done,error,ov;
    wire [11:0] od[0:3];wire [7:0] oi[0:3];
    genvar g;
    generate for(g=0;g<4;g=g+1) begin: impl
        ntt_core #(.IMPL(g)) dut(clk,rst_n,load_valid,lr[g],load_data,start,inverse,sr[g],busy[g],done[g],error[g],ov[g],out_ready,od[g],oi[g]);
    end endgenerate
    integer f,n,i,s,iv,num,expected[0:255],x[0:255],cycles,got,stall,first,phase;
    integer compare_i;
    always @(posedge clk) begin
        #1;
        for(compare_i=1;compare_i<4;compare_i=compare_i+1)
            if({lr[compare_i],sr[compare_i],busy[compare_i],done[compare_i],error[compare_i],ov[compare_i],od[compare_i],oi[compare_i]} !==
               {lr[0],sr[0],busy[0],done[0],error[0],ov[0],od[0],oi[0]}) $fatal(1,"reducers differ");
    end
    task step;
        input r,l,st,inv,ready;
        input [11:0] data;
        begin
            @(negedge clk);rst_n=r;load_valid=l;start=st;inverse=inv;out_ready=ready;load_data=data;
            @(posedge clk);#2;
        end
    endtask
    task reset_core;
        begin step(0,0,0,0,0,0);step(1,0,0,0,0,0);
            if(lr[0]!==1 || sr[0]!==0 || busy[0]!==0 || ov[0]!==0 || done[0]!==0 || error[0]!==0) $fatal(1,"reset state");
        end
    endtask
    task load_block;
        input integer invalid;
        integer j;
        begin
            step(1,0,1,0,0,0); // premature start ignored
            for(j=0;j<256;j=j+1) begin
                if(j%13==0)step(1,0,0,0,0,0);
                if(lr[0]!==1) $fatal(1,"load_ready early drop");
                step(1,1,0,0,0,(invalid!=0 && j==127)?12'd4095:x[j][11:0]);
            end
            if(lr[0]!==0 || sr[0]!==1) $fatal(1,"load length");
            step(1,1,0,0,0,4095); // full block: extra input ignored
        end
    endtask
    initial begin
        reset_core();
        f=$fopen("tb/vectors/ntt.txt","r");if(!f)$fatal(1,"open NTT vectors");
        for(n=0;n<48;n=n+1) begin
            s=$fscanf(f,"%d",iv);if(s!=1)$fatal(1,"mode parse");
            for(i=0;i<256;i=i+1) begin s=$fscanf(f,"%d",x[i]);if(s!=1)$fatal(1,"input parse");end
            for(i=0;i<256;i=i+1) begin s=$fscanf(f,"%d",expected[i]);if(s!=1)$fatal(1,"output parse");end
            load_block(0);step(1,0,1,iv,0,0);
            cycles=0;got=0;stall=0;first=-1;
            while(done[0]!==1) begin
                @(negedge clk);
                start=1;inverse=!iv;load_valid=1;load_data=4095; // busy ignores inputs
                out_ready=(n<2 || cycles%5!=0);
                if(busy[0]!==1 || lr[0]!==0 || sr[0]!==0) $fatal(1,"busy handshake");
                if(ov[0]===1) begin
                    if(first<0)first=cycles;
                    if(got>=256 || oi[0]!==got[7:0] || od[0]!==expected[got][11:0]) $fatal(1,"NTT vector=%0d idx=%0d expected=%0d got=%0d",n,got,expected[got],od[0]);
                    if(out_ready)got=got+1;else stall=stall+1;
                end
                @(posedge clk);#2;cycles=cycles+1;
                if(cycles>12000)$fatal(1,"timeout");
            end
            if(got!=256 || error[0]!==0 || first!=(iv?8065:6273) || cycles!=(iv?8576:6784)+stall)
                $fatal(1,"block count/timing n=%0d got=%0d first=%0d cycles=%0d stall=%0d",n,got,first,cycles,stall);
            step(1,0,0,0,0,0);if(done[0]!==0)$fatal(1,"done pulse");
        end
        $fclose(f);
        load_block(1);step(1,0,1,0,0,0);
        if(done[0]!==1 || error[0]!==1 || lr[0]!==1)$fatal(1,"invalid block not rejected");
        // Reset/reload from every processing state, including a stalled output.
        for(phase=0;phase<=8;phase=phase+1) begin
            reset_core();
            if(phase==0)step(1,1,0,0,0,1);
            else begin
                load_block(0);step(1,0,1,1,0,0);cycles=0;
                while(impl[0].dut.state!=phase && cycles<10000)begin step(1,0,0,0,0,0);cycles=cycles+1;end
                if(impl[0].dut.state!=phase)$fatal(1,"phase timeout");
            end
            reset_core();
        end
        // Successful forward impulse after resets.
        for(i=0;i<256;i=i+1)x[i]=(i==0);
        load_block(0);step(1,0,1,0,0,0);got=0;cycles=0;
        while(done[0]!==1) begin
            @(negedge clk);out_ready=1;
            if(ov[0]===1) begin if(oi[0]!==got[7:0] || od[0]!==((got%2==0)?12'd1:12'd0))$fatal(1,"reset recovery");got=got+1;end
            @(posedge clk);#2;cycles=cycles+1;if(cycles>8000)$fatal(1,"recovery timeout");
        end
        if(got!=256)$fatal(1,"recovery length");
        $display("PASS RTL 48 blocks x 4 reducers, stalls, invalid input and reset recovery");$finish;
    end
endmodule
