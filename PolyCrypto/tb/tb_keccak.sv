`timescale 1ns/1ps
module tb_keccak;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,start=0,iv=0,ready=0;reg [1:0] mode=0;reg [31:0] msg_len=0,xof_len=0;reg [7:0] id=0;
 wire sr,busy,ir,ov,done;wire [7:0] od;
 keccak_sponge dut(clk,rst_n,start,mode,msg_len,xof_len,sr,busy,iv,id,ir,ov,od,ready,done);
 integer f,n,k,i,m,l,xlen,olen,rate,rc,cycles,got,sent,ib,ob,phase,baseline;
 integer msg[0:1023],expected[0:1023];
 task reset_dut;
 begin @(negedge clk);rst_n=0;start=0;iv=0;ready=0;@(posedge clk);#2;
 @(negedge clk);rst_n=1;@(posedge clk);#2;if({sr,busy,ir,ov,done}!==5'b10000 || dut.s!==1600'd0)$fatal(1,"reset");end
 endtask
 task launch;
 begin @(negedge clk);start=1;mode=m[1:0];msg_len=l;xof_len=xlen;iv=0;ready=0;@(posedge clk);#2;end
 endtask
 task execute;
 begin launch();cycles=0;got=0;sent=0;ib=0;ob=0;
 while(done!==1)begin
 @(negedge clk);start=1;mode=1;msg_len=9;xof_len=7;iv=(cycles%7!=0);ready=(cycles%5!=0);id=8'hff;
 if(sr!==0 || busy!==1)$fatal(1,"busy");
 if(ir)begin if(sent>=l)$fatal(1,"excess input");id=msg[sent][7:0];if(iv)sent=sent+1;else ib=ib+1;end
 if(ov)begin if(got>=olen || od!==expected[got][7:0])$fatal(1,"hash vector %0d byte %0d expected %0d got %0d",k,got,expected[got],od);
 if(ready)got=got+1;else ob=ob+1;end
 @(posedge clk);#2;cycles=cycles+1;if(cycles>10000)$fatal(1,"timeout");end
 rate=(m==1)?72:((m==2)?168:136);
 baseline=l+1+24*(l/rate+1+((olen>0)?(olen-1)/rate:0))+olen;
 if(sent!=l || got!=olen || cycles!=baseline+ib+ob || sr!==1 || dut.s!==1600'd0)$fatal(1,"hash length/timing/clear");
 @(negedge clk);start=0;iv=0;ready=0;@(posedge clk);#2;if(done!==0)$fatal(1,"done pulse");end
 endtask
 initial begin reset_dut();f=$fopen("tb/vectors/hash.txt","r");if(!f)$fatal(1,"open hash");rc=$fscanf(f,"%d",n);if(rc!=1)$fatal(1,"count");
 for(k=0;k<n;k=k+1)begin rc=$fscanf(f,"%d %d %d %d",m,l,xlen,olen);if(rc!=4)$fatal(1,"header");
 for(i=0;i<l;i=i+1)begin rc=$fscanf(f,"%d",msg[i]);if(rc!=1)$fatal(1,"input");end
 for(i=0;i<olen;i=i+1)begin rc=$fscanf(f,"%d",expected[i]);if(rc!=1)$fatal(1,"output");end
 execute();end
 $fclose(f);
 // Reset in every FSM state; repeat last known vector after each reset.
 for(phase=0;phase<5;phase=phase+1)begin reset_dut();if(phase!=0)begin launch();cycles=0;
 while(dut.state!=phase && cycles<5000)begin @(negedge clk);start=0;iv=1;id=0;ready=0;@(posedge clk);#2;cycles=cycles+1;end
 if(dut.state!=phase)$fatal(1,"reset target");end
 reset_dut();execute();end
 $display("PASS RTL SHA3/SHAKE: %0d vectors, stalls and reset recovery",n);$finish;
 end
endmodule
