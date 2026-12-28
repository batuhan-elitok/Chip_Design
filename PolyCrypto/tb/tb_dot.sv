`timescale 1ns/1ps
module tb_dot;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,start=0,in_valid=0,out_ready=0;
 reg [11:0] a0=0,a1=0,b0=0,b1=0;
 wire [3:0] sr,busy,ir,ov,done,error;
 wire [11:0] od[0:3];wire [7:0] oi[0:3];
 genvar g;generate for(g=0;g<4;g=g+1)begin:impl
 ntt_dot_core #(.IMPL(g),.K(4)) dut(clk,rst_n,start,sr[g],busy[g],in_valid,ir[g],a0,a1,b0,b1,ov[g],out_ready,od[g],oi[g],done[g],error[g]);
 end endgenerate
 integer f,n,k,i,rc,j;
 integer x[0:2047],expected[0:255];
 always @(posedge clk)begin #1;
 if(rst_n)for(j=1;j<4;j=j+1)
 if({sr[j],busy[j],ir[j],ov[j],done[j],error[j],od[j],oi[j]}!=={sr[0],busy[0],ir[0],ov[0],done[0],error[0],od[0],oi[0]})$fatal(1,"dot reducer mismatch");
 end
 task reset_dut;
 begin @(negedge clk);rst_n=0;start=0;in_valid=0;out_ready=0;@(posedge clk);#2;
 @(negedge clk);rst_n=1;@(posedge clk);#2;
 if({sr[0],busy[0],ir[0],ov[0],done[0],error[0]}!==6'b100000)$fatal(1,"dot reset");end
 endtask
 task launch;
 begin @(negedge clk);start=1;in_valid=0;out_ready=0;if(sr[0]!==1)$fatal(1,"not ready");@(posedge clk);#2;end
 endtask
 task execute(input integer invalid_at,input integer use_stalls,input integer abort_after);
 integer sent,got,cycles,stalls;
 begin
 launch();sent=0;got=0;cycles=0;stalls=0;
 while(done[0]!==1 && (abort_after<0 || cycles<abort_after))begin
 @(negedge clk);start=1;in_valid=ir[0] && sent<512 && (!use_stalls || cycles%7!=0);
 out_ready=!use_stalls || cycles%5!=0;
 if(in_valid)begin
 a0=sent==invalid_at?12'd4095:x[4*sent][11:0];a1=x[4*sent+1][11:0];b0=x[4*sent+2][11:0];b1=x[4*sent+3][11:0];
 sent=sent+1;
 end
 if(ir[0] && !in_valid || ov[0] && !out_ready)stalls=stalls+1;
 if(ov[0])begin
 if(invalid_at>=0 || got>=256 || oi[0]!==got[7:0] || od[0]!==expected[got][11:0])$fatal(1,"dot vector %0d coefficient %0d",k,got);
 if(out_ready)got=got+1;
 end
 @(posedge clk);#2;cycles=cycles+1;if(cycles>12000)$fatal(1,"dot timeout");
 end
 if(abort_after>=0)reset_dut();
 else begin
 if(sent!=512 || got!=(invalid_at>=0?0:256) || error[0]!==(invalid_at>=0) || cycles!=(invalid_at>=0?6912:7168)+stalls)$fatal(1,"dot completion cycles=%0d stalls=%0d sent=%0d got=%0d",cycles,stalls,sent,got);
 @(negedge clk);start=0;in_valid=0;out_ready=0;@(posedge clk);#2;
 if(done[0]!==0 || sr[0]!==1)$fatal(1,"dot done pulse");
 end
 end endtask
 initial begin reset_dut();f=$fopen("tb/vectors/dot.txt","r");if(!f)$fatal(1,"open dot");
 rc=$fscanf(f,"%d",n);if(rc!=1)$fatal(1,"count");
 for(k=0;k<n;k=k+1)begin
 for(i=0;i<2048;i=i+1)begin rc=$fscanf(f,"%d",x[i]);if(rc!=1)$fatal(1,"input");end
 for(i=0;i<256;i=i+1)begin rc=$fscanf(f,"%d",expected[i]);if(rc!=1)$fatal(1,"expected");end
 execute(-1,k!=0,-1);
 end
 $fclose(f);execute(0,0,-1);execute(127,1,-1);execute(511,0,-1);
 execute(-1,0,1);execute(-1,0,-1);execute(-1,0,3073);execute(-1,0,-1);execute(0,0,3073);execute(-1,0,-1);
 $display("PASS RTL dot (K=4): %0d vectors x 4 reducers + malformed/reset recovery",n);$finish;
 end
endmodule
