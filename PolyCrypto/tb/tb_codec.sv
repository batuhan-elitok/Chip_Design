`timescale 1ns/1ps
module tb_codec;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,start=0,dec=0,quant=0,civ=0,biv=0,cr=0,br=0;
 reg [3:0] width=1;reg [11:0] ci=0;reg [7:0] bi=0;
 wire sr,busy,cir,bir,cov,bov,done,error;wire [11:0] co;wire [7:0] bo;
 mlkem_codec dut(clk,rst_n,start,dec,quant,width,sr,busy,civ,ci,cir,biv,bi,bir,cov,co,cr,bov,bo,br,done,error);
 integer f,n,k,i,dd,qq,w,len,olen,err,rc,sent,got,cycles,ib,ob;
 integer src[0:383],exp[0:383];
 task reset_dut;begin
  @(negedge clk);rst_n=0;start=0;civ=0;biv=0;cr=0;br=0;@(posedge clk);#2;
  @(negedge clk);rst_n=1;@(posedge clk);#2;if(sr!==1||busy!==0||cov!==0||bov!==0||done!==0||dut.bufreg!==0)$fatal(1,"reset");
 end endtask
 task execute;begin
  @(negedge clk);start=1;dec=dd;quant=qq;width=w;civ=0;biv=0;cr=0;br=0;@(posedge clk);#2;
  sent=0;got=0;cycles=0;ib=0;ob=0;
  while(done!==1)begin
   @(negedge clk);start=1;dec=!dd;quant=!qq;width=0;
   civ=(sent<len)&&(cycles%7!=0);biv=civ;ci=sent<len?src[sent]:0;bi=ci[7:0];cr=cycles%5!=0;br=cr;
   if(sr!==0||busy!==1)$fatal(1,"codec busy");
   if(dd?(cir||bov):(bir||cov))$fatal(1,"inactive channel");
   if(dd?bir:cir)begin if(civ)sent=sent+1;else ib=ib+1;end
   if(dd?cov:bov)begin
    if(got>=olen||(dd?(co!==exp[got][11:0]):(bo!==exp[got][7:0])))$fatal(1,"codec vector %0d output %0d",k,got);
    if(cr)got=got+1;else ob=ob+1;
   end
   @(posedge clk);#2;cycles=cycles+1;if(cycles>4000)$fatal(1,"codec timeout");
  end
  if(sent!=len||got!=olen||error!==err[0]||sr!==1||cycles!=len+olen+ib+ob+(dd?(qq?2*olen:olen):(qq?3*len:0))||dut.bufreg!==0)$fatal(1,"codec completion cycles=%0d exp=%0d",cycles,len+olen+ib+ob+(dd?(qq?2*olen:olen):(qq?3*len:0)));
  @(negedge clk);start=0;civ=0;biv=0;cr=0;br=0;@(posedge clk);#2;if(done!==0||error!==0)$fatal(1,"pulse");
 end endtask
 task invalid_command(input [3:0] d,input q);begin
  @(negedge clk);start=1;width=d;quant=q;@(posedge clk);#2;if(!done||!error||!sr)$fatal(1,"invalid command");
  @(negedge clk);start=0;@(posedge clk);#2;if(done||error)$fatal(1,"pulse invalid");
 end endtask
 initial begin reset_dut();f=$fopen("tb/vectors/codec.txt","r");if(!f)$fatal(1,"open");rc=$fscanf(f,"%d",n);if(rc!=1)$fatal(1,"count");
  for(k=0;k<n;k=k+1)begin
   rc=$fscanf(f,"%d %d %d %d %d %d",dd,qq,w,len,olen,err);if(rc!=6)$fatal(1,"header");
   for(i=0;i<len;i=i+1)begin rc=$fscanf(f,"%d",src[i]);if(rc!=1)$fatal(1,"src");end
   for(i=0;i<olen;i=i+1)begin rc=$fscanf(f,"%d",exp[i]);if(rc!=1)$fatal(1,"exp");end
   execute();
  end
  $fclose(f);invalid_command(0,0);invalid_command(13,0);invalid_command(12,1);
  @(negedge clk);start=1;dec=0;quant=0;width=12;@(posedge clk);#2;
  @(negedge clk);start=0;civ=1;ci=123;@(posedge clk);#2;reset_dut();execute();
  $display("PASS RTL codec: %0d vectors, invalid commands and reset",n);$finish;
 end
endmodule
