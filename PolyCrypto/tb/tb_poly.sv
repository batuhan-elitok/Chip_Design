`timescale 1ns/1ps
module tb_poly;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,load_valid=0,start=0,out_ready=0;
 reg [11:0] load_data=0;
 wire [3:0] lr,sr,busy,done,error,ov;wire [11:0] od[0:3];wire [7:0] oi[0:3];
 genvar g;generate for(g=0;g<4;g=g+1)begin:impl
 poly_mul_core #(.IMPL(g)) dut(clk,rst_n,load_valid,load_data,lr[g],start,sr[g],busy[g],done[g],error[g],ov[g],out_ready,od[g],oi[g]);
 end endgenerate
 integer f,n,k,i,rc,cycles,got,stall,j,phase,first;
 integer x[0:511],expected[0:255];
 always @(posedge clk)begin #1;
 if(rst_n)for(j=1;j<4;j=j+1)
 if({lr[j],sr[j],busy[j],done[j],error[j],ov[j],od[j],oi[j]}!=={lr[0],sr[0],busy[0],done[0],error[0],ov[0],od[0],oi[0]})$fatal(1,"poly reducer mismatch");
 end
 task tick(input r,l,s,ready,input [11:0] d);
 begin @(negedge clk);rst_n=r;load_valid=l;start=s;out_ready=ready;load_data=d;@(posedge clk);#2;end
 endtask
 task reset_dut;
 begin tick(0,0,0,0,0);tick(1,0,0,0,0);if({lr[0],sr[0],busy[0],done[0],error[0],ov[0]}!==6'b100000)$fatal(1,"reset");end
 endtask
 task load_block(input integer invalid);
 integer m;
 begin tick(1,0,1,0,0);for(m=0;m<512;m=m+1)begin
 if(m%17==0)tick(1,0,0,0,0);if(lr[0]!==1)$fatal(1,"load early");
 tick(1,1,0,0,(invalid && m==0)?12'd4095:x[m][11:0]);end
 if(sr[0]!==1 || lr[0]!==0)$fatal(1,"load size");tick(1,1,0,0,4095);
 end endtask
 task execute(input integer use_stalls);
 begin tick(1,0,1,0,0);cycles=0;got=0;stall=0;
 while(done[0]!==1)begin
 @(negedge clk);load_valid=1;load_data=4095;start=1;out_ready=(!use_stalls || cycles%5!=0);
 if(busy[0]!==1 || lr[0]!==0 || sr[0]!==0)$fatal(1,"busy handshake");
 if(ov[0])begin
 if(got>=256 || oi[0]!==got[7:0] || od[0]!==expected[got][11:0])$fatal(1,"poly vector %0d coefficient %0d",k,got);
 if(out_ready)got=got+1;else stall=stall+1;
 end
 @(posedge clk);#2;cycles=cycles+1;if(cycles>15000)$fatal(1,"timeout");end
 if(got!=256 || error[0]!==0 || cycles!=11779+stall)$fatal(1,"poly timing %0d stall %0d got %0d",cycles,stall,got);
 tick(1,0,0,0,0);if(done[0]!==0)$fatal(1,"done pulse");
 end endtask
 initial begin reset_dut();f=$fopen("tb/vectors/poly.txt","r");if(!f)$fatal(1,"open poly");
 rc=$fscanf(f,"%d",n);if(rc!=1)$fatal(1,"count");
 for(k=0;k<n;k=k+1)begin
 for(i=0;i<512;i=i+1)begin rc=$fscanf(f,"%d",x[i]);if(rc!=1)$fatal(1,"input");end
 for(i=0;i<256;i=i+1)begin rc=$fscanf(f,"%d",expected[i]);if(rc!=1)$fatal(1,"expected");end
 load_block(0);execute(k!=0);end
 $fclose(f);load_block(1);tick(1,0,1,0,0);if({done[0],error[0],lr[0]}!==3'b111)$fatal(1,"bad block");
 for(phase=0;phase<5;phase=phase+1)begin reset_dut();
 if(phase==0)tick(1,1,0,0,1);else begin load_block(0);tick(1,0,1,0,0);cycles=0;
 while(impl[0].dut.state!=phase && cycles<12000)begin tick(1,0,0,0,0);cycles=cycles+1;end
 if(impl[0].dut.state!=phase)$fatal(1,"reset target");end
 reset_dut();load_block(0);execute(0);end
 $display("PASS RTL poly: %0d vectors x 4 reducers + invalid/reset recovery",n);$finish;
 end
endmodule
