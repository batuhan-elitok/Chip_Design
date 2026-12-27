`timescale 1ns/1ps
module tb_unified;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,start=0,abort=0,iv=0,il=0,ready=0;
 reg [1:0] operation=0;reg [7:0] data=0;
 wire sr,busy,ir,ov,ol,done,error;wire [7:0] od;
 mlkem_unified_core dut(.clk(clk),.rst_n(rst_n),.start(start),.abort(abort),.operation(operation),.start_ready(sr),.busy(busy),
  .in_valid(iv),.in_data(data),.in_last(il),.in_ready(ir),.out_valid(ov),.out_data(od),.out_last(ol),.out_ready(ready),.done(done),.error(error));
 integer f,n,k,i,rc,job,ni,no,base_cycles,last_cycles;
 reg [7:0] stimulus[0:4735],expected[0:4735],captured[0:4735];
 reg [7:0] ek[0:1567],dk[0:3167],ct[0:1567],ss[0:31];
 integer v;
 task verify_wipe;
 integer j;begin
  for(j=0;j<8192;j=j+1)if(dut.bytes_ram.mem[j]!==8'd0)$fatal(1,"byte scratch wipe addr %0d",j);
  for(j=0;j<2048;j=j+1)if(dut.polys_ram.mem[j]!==24'd0)$fatal(1,"poly scratch wipe addr %0d",j);
  for(j=0;j<256;j=j+1)begin
   if(dut.ntt.ram.mem[j]!==12'd0 || dut.dot.ram.mem[j]!==12'd0 || dut.sampler.mem[j]!==12'd0)$fatal(1,"leaf scratch wipe addr %0d",j);
  end
  if({dut.ntt.u,dut.ntt.v,dut.ntt.wr0,dut.ntt.wr1}!==48'd0)$fatal(1,"NTT registers not wiped");
  if({dut.dot.ar0,dut.dot.ar1,dut.dot.br0,dut.dot.br1,dut.dot.ram_dout_a,dut.dot.ram_dout_b,dut.dot.p00,dut.dot.p11,dut.dot.pg,dut.dot.p01}!==120'd0)$fatal(1,"dot registers not wiped");
  if({dut.sampler.lo,dut.sampler.mid,dut.sampler.a,dut.sampler.b}!==40'd0 || dut.sponge.s!==1600'd0 || dut.codec.bufreg!==24'd0)$fatal(1,"leaf data registers not wiped");
  if(dut.diff!==0||dut.mismatch!==0||dut.active_operation!==0||dut.even_buf!==12'd0)$fatal(1,"controller scratch wipe");
 end endtask
 task await_ready(input integer terminal);
 integer t;begin
  t=0;
  while(sr!==1)begin
   @(negedge clk);if(ov!==0||ir!==0||ol!==0)$fatal(1,"unexpected IO while wiping");
   @(posedge clk);#1;t=t+1;if(t>8250)$fatal(1,"wipe timeout");
  end
  if(busy!==0||done!==(terminal!=0)||error!==(terminal==2))$fatal(1,"terminal status %0d",terminal);
  verify_wipe();
  @(negedge clk);start=0;iv=0;il=0;ready=0;@(posedge clk);#1;
  if(done!==0||error!==0||sr!==1)$fatal(1,"terminal pulse");
 end endtask
 task reset_dut;
 begin
  @(negedge clk);rst_n=0;start=0;abort=0;iv=0;il=0;ready=0;@(posedge clk);#1;
  @(negedge clk);rst_n=1;@(posedge clk);#1;await_ready(0);
 end endtask
 // frame_kind: 0 normal; 1 early last; 2 missing last. terminal: 1 success; 2 failure.
 // stop_pc >= 0 abort/reset during compute; stop_out >= 0 abort after partial output.
 task execute(input integer stalls,input integer frame_kind,input integer terminal,input integer stop_pc,input integer stop_out,input integer reset_stop);
 integer sent,got,cycles,stopped,compare_beats,select_beats;
 reg held,held_last;reg [7:0] held_data;
 begin
  @(negedge clk);if(sr!==1)$fatal(1,"launch while busy");operation=job[1:0];start=1;iv=0;il=0;ready=0;
  @(posedge clk);#1;sent=0;got=0;cycles=0;stopped=0;compare_beats=0;select_beats=0;held=0;held_last=0;held_data=0;
  while(done!==1 && stopped==0)begin
   @(negedge clk);
   // Deliberately perturb operation and start while busy; accepted job must not change.
   operation=(job+cycles+1)%4;start=(cycles%11==0);iv=sent<ni&&(!stalls||cycles%7!=0);
   data=sent<ni?stimulus[sent]:0;
   il=iv&&((frame_kind==1)?(sent==0):(frame_kind==2?1'b0:(sent==ni-1)));
   ready=!stalls||cycles%5!=0;
   if(held&&(ov!==1||od!==held_data||ol!==held_last))$fatal(1,"stalled output/last changed");
   if(!ov&&ol)$fatal(1,"last without valid");
   if(job!=3&&dut.state!=0&&dut.active_operation!==job[1:0])$fatal(1,"operation not latched");
   if(dut.state==4&&dut.op==12&&dut.mode==1)compare_beats=compare_beats+1;
   if(dut.state==4&&dut.op==13&&dut.sub_phase==1)select_beats=select_beats+1;
   if((stop_pc>=0&&dut.state==4&&dut.pc==stop_pc)||(stop_out>=0&&got==stop_out&&ov))begin
    stopped=1;start=0;iv=0;il=0;ready=0;if(reset_stop)rst_n=0;else abort=1;
   end else begin
    if(ir&&iv)sent=sent+1;
    if(ov)begin
     if(terminal==2||sent!=ni||got>=no||od!==expected[got]||ol!==(got==no-1))$fatal(1,"job %0d vector %0d byte %0d",job,k,got);
     if(job==2&&(compare_beats!=1568||select_beats!=32))$fatal(1,"early output/compare/select");
     if(ready)begin captured[got]=od;got=got+1;end
    end
   end
   held=ov&&!ready;held_data=od;held_last=ol;
   @(posedge clk);#1;cycles=cycles+1;if(cycles>500000)$fatal(1,"unified timeout job=%0d pc=%0d",job,dut.pc);
  end
  if(stopped)begin
   @(negedge clk);start=0;abort=0;rst_n=1;iv=0;il=0;ready=0;@(posedge clk);#1;await_ready(reset_stop?0:2);
  end else begin
   if(got!=(terminal==2?0:no)||error!==(terminal==2)||sr!==1||stop_pc>=0||stop_out>=0)$fatal(1,"completion job %0d",job);
   if(terminal==1&&sent!=ni)$fatal(1,"input count");
   if(frame_kind==1&&sent!=1)$fatal(1,"early frame accepted too much");
   if(frame_kind==2&&sent!=ni)$fatal(1,"missing last count");
   verify_wipe();last_cycles=cycles;
   $display("PASS RTL unified ML-KEM-1024 job=%0d vector=%0d cycles=%0d stalls=%0d terminal=%0d",job,k,cycles,stalls,terminal);
   @(negedge clk);start=0;iv=0;il=0;ready=0;@(posedge clk);#1;if(done||error||!sr)$fatal(1,"status pulse");
  end
 end endtask
 initial begin
  reset_dut();f=$fopen("tb/vectors/unified.txt","r");if(!f)$fatal(1,"unified vector file");
  rc=$fscanf(f,"%d",n);if(rc!=1||n!=16)$fatal(1,"vector count");
  for(k=0;k<n;k=k+1)begin
   rc=$fscanf(f,"%d %d %d",job,ni,no);if(rc!=3)$fatal(1,"vector header");
   if(!((job==0&&ni==64&&no==4736)||(job==1&&ni==1600&&no==1600)||(job==2&&ni==4736&&no==32)))$fatal(1,"vector length");
   for(i=0;i<ni;i=i+1)begin rc=$fscanf(f,"%d",v);if(rc!=1||v<0||v>255)$fatal(1,"input");stimulus[i]=v[7:0];end
   for(i=0;i<no;i=i+1)begin rc=$fscanf(f,"%d",v);if(rc!=1||v<0||v>255)$fatal(1,"expected");expected[i]=v[7:0];end
   // Feed actual previous hardware outputs to the next operation, checking each byte.
   if(k%4==1)for(i=0;i<1568;i=i+1)begin if(stimulus[i]!==ek[i])$fatal(1,"chain ek");stimulus[i]=ek[i];end
   if(k%4==2)begin
    for(i=0;i<3168;i=i+1)begin if(stimulus[i]!==dk[i])$fatal(1,"chain dk");stimulus[i]=dk[i];end
    for(i=0;i<1568;i=i+1)begin if(stimulus[3168+i]!==ct[i])$fatal(1,"chain ct");stimulus[3168+i]=ct[i];end
   end
   execute(0,0,1,-1,-1,0);
   if(job==0)begin for(i=0;i<1568;i=i+1)ek[i]=captured[i];for(i=0;i<3168;i=i+1)dk[i]=captured[1568+i];end
   if(job==1)begin for(i=0;i<32;i=i+1)ss[i]=captured[i];for(i=0;i<1568;i=i+1)ct[i]=captured[32+i];end
   if(k%4==2)begin for(i=0;i<32;i=i+1)if(captured[i]!==ss[i])$fatal(1,"chain ss");base_cycles=last_cycles;end
   if(k%4==3&&last_cycles!=base_cycles)$fatal(1,"same key ciphertext-dependent cycles");
   // Stalls + error recovery on same job, also check last under backpressure.
   if(k<3)begin
    execute(1,0,1,-1,-1,0);
    execute(0,1,2,-1,-1,0);execute(0,2,2,-1,-1,0);
    execute(1,0,1,5,-1,0);execute(1,0,1,-1,-1,0);
   end
  end
  $fclose(f);
  // Last vector is a validly framed altered ciphertext, not an error.
  execute(1,0,1,17,-1,1);execute(1,0,1,-1,8,0);execute(1,0,1,-1,-1,0);
  stimulus[3104]=stimulus[3104]^8'h01;execute(0,0,2,-1,-1,0);stimulus[3104]=stimulus[3104]^8'h01;
  job=3;ni=0;no=0;execute(0,0,2,-1,-1,0);
  // Recover from invalid opcode, without reset.
  job=2;ni=4736;no=32;execute(1,0,1,-1,-1,0);
  $display("PASS RTL unified ML-KEM-1024: mixed operations, real output chain, frame validation, reset/abort, stalls, rejection and leaf+parent wipe");$finish;
 end
 initial begin #300000000;$fatal(1,"global timeout");end
endmodule
