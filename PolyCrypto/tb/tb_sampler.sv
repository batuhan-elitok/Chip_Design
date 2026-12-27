`timescale 1ns/1ps
module tb_sampler;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,start=0,cbd=0,seed=0,iv=0,ready=0;reg [7:0] data=0;
 wire sr0,b0,ir0,ov0,done0,err0,sr1,b1,ir1,ov1,done1,err1;
 wire [11:0] od0,od1;wire [7:0] idx0,idx1;
 mlkem_sampler raw(clk,rst_n,start&&!seed,cbd,sr0,b0,iv&&!seed,data,ir0,ov0,od0,idx0,ready&&!seed,done0,err0);
 mlkem_seed_sampler hashed(clk,rst_n,start&&seed,cbd,sr1,b1,iv&&seed,data,ir1,ov1,od1,idx1,ready&&seed,done1,err1);
 wire sr=seed?sr1:sr0, busy=seed?b1:b0, ir=seed?ir1:ir0, ov=seed?ov1:ov0, done=seed?done1:done0, error=seed?err1:err0;
 wire [11:0] od=seed?od1:od0;wire [7:0] idx=seed?idx1:idx0;
 integer f,n,k,i,ss,cc,len,olen,err,rc,sent,got,cycles,j;
 integer src[0:839],exp[0:255];
 task reset_dut;begin
  @(negedge clk);rst_n=0;start=0;iv=0;ready=0;@(posedge clk);#2;
  @(negedge clk);rst_n=1;@(posedge clk);#2;if(sr!==1||busy!==0||ov!==0||done!==0)$fatal(1,"reset");
 end endtask
 task execute;begin
  @(negedge clk);seed=ss;cbd=cc;start=1;iv=0;ready=0;@(posedge clk);#2;
  sent=0;got=0;cycles=0;
  while(done!==1)begin
   @(negedge clk);start=1;cbd=!cc;iv=(sent<len)&&(cycles%7!=0);data=sent<len?src[sent]:0;ready=cycles%5!=0;
   if(sr!==0||busy!==1)$fatal(1,"sampler busy");
   if(ir&&iv)sent=sent+1;
   if(ov)begin
    if(got>=olen||od!==exp[got][11:0]||idx!==got[7:0])$fatal(1,"sample %0d coeff %0d got %0d expected %0d",k,got,od,exp[got]);
    if(ready)got=got+1;
   end
   @(posedge clk);#2;cycles=cycles+1;if(cycles>8000)$fatal(1,"timeout sampler");
  end
  if(sent!=len||got!=olen||error!==err[0]||sr!==1)$fatal(1,"sampler completion");
  for(j=0;j<256;j=j+1)begin if(seed)begin if(hashed.sampler.mem[j]!==0)$fatal(1,"hash sampler clear");end else if(raw.mem[j]!==0)$fatal(1,"raw clear");end
  @(negedge clk);start=0;iv=0;ready=0;@(posedge clk);#2;if(done!==0||error!==0)$fatal(1,"pulse");
 end endtask
 initial begin reset_dut();f=$fopen("tb/vectors/sampler.txt","r");if(!f)$fatal(1,"open");rc=$fscanf(f,"%d",n);if(rc!=1)$fatal(1,"count");
  for(k=0;k<n;k=k+1)begin
   rc=$fscanf(f,"%d %d %d %d %d",ss,cc,len,olen,err);if(rc!=5)$fatal(1,"header");
   for(i=0;i<len;i=i+1)begin rc=$fscanf(f,"%d",src[i]);if(rc!=1)$fatal(1,"src");end
   for(i=0;i<olen;i=i+1)begin rc=$fscanf(f,"%d",exp[i]);if(rc!=1)$fatal(1,"exp");end
   execute();
  end
  $fclose(f);
  // Interrupt a partially received seed, then repeat last vector.
  @(negedge clk);seed=1;cbd=1;start=1;@(posedge clk);#2;
  @(negedge clk);start=0;iv=1;data=7;@(posedge clk);#2;reset_dut();execute();
  $display("PASS RTL sampler: %0d vectors and reset recovery",n);$finish;
 end
endmodule
