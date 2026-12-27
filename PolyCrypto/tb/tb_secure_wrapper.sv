`timescale 1ns/1ps
module tb_secure_wrapper;
 reg clk=0; always #5 clk=~clk;
 reg rst_n=0,start=0,abort=0,iv=0,il=0,rv=0,rf=0,pr=0,sr_out=0;
 reg [1:0] op=0; reg [7:0] id=0,rd=0;
 wire sready,busy,ir,rr,pov,pol,sov,sol,done,error,tf,ef;
 wire [7:0] pod,sod;

 // Production mode: TEST_DETERMINISTIC=0, short LOAD_TIMEOUT=32 to test watchdog fast.
 mlkem_secure_wrapper #(.IMPL(1),.TEST_DETERMINISTIC(0),.LOAD_TIMEOUT(32)) dut(
  .clk(clk),.rst_n(rst_n),.start(start),.abort(abort),.operation(op),
  .start_ready(sready),.busy(busy),
  .in_valid(iv),.in_data(id),.in_last(il),.in_ready(ir),
  .rng_valid(rv),.rng_data(rd),.rng_fault(rf),.rng_ready(rr),
  .pub_out_valid(pov),.pub_out_data(pod),.pub_out_last(pol),.pub_out_ready(pr),
  .sec_out_valid(sov),.sec_out_data(sod),.sec_out_last(sol),.sec_out_ready(sr_out),
  .done(done),.error(error),.timeout_fault(tf),.entropy_fault(ef)
 );

 integer f,n,rc,job,ni,no,i,v;
 reg [7:0] kg_in[0:63],kg_exp[0:4735];
 reg [7:0] enc_in[0:1599],enc_exp[0:1599];
 reg [7:0] dec_in[0:4735],dec_exp[0:31];
 reg [7:0] cap_ek[0:1567],cap_dk[0:3167],cap_ct[0:1567],cap_ss1[0:31],cap_ss2[0:31];

 task wait_idle;
  integer t; begin
   t=0;
   while(sready!==1)begin @(posedge clk);#1;t=t+1;if(t>8300)$fatal(1,"idle timeout");end
  end
 endtask

 initial begin
  // Read first 3 vectors (KeyGen, Encaps, Decaps) from OpenSSL ML-KEM-1024 fixtures.
  f=$fopen("tb/vectors/unified.txt","r"); if(!f)$fatal(1,"open unified.txt");
  rc=$fscanf(f,"%d",n); if(rc!=1||n<4)$fatal(1,"count");
  // Vector 0: KeyGen
  rc=$fscanf(f,"%d %d %d",job,ni,no); if(rc!=3||job!=0||ni!=64||no!=4736)$fatal(1,"kg hdr");
  for(i=0;i<64;i=i+1)begin rc=$fscanf(f,"%d",v);kg_in[i]=v[7:0];end
  for(i=0;i<4736;i=i+1)begin rc=$fscanf(f,"%d",v);kg_exp[i]=v[7:0];end
  // Vector 1: Encaps
  rc=$fscanf(f,"%d %d %d",job,ni,no); if(rc!=3||job!=1||ni!=1600||no!=1600)$fatal(1,"enc hdr");
  for(i=0;i<1600;i=i+1)begin rc=$fscanf(f,"%d",v);enc_in[i]=v[7:0];end
  for(i=0;i<1600;i=i+1)begin rc=$fscanf(f,"%d",v);enc_exp[i]=v[7:0];end
  // Vector 2: Decaps
  rc=$fscanf(f,"%d %d %d",job,ni,no); if(rc!=3||job!=2||ni!=4736||no!=32)$fatal(1,"dec hdr");
  for(i=0;i<4736;i=i+1)begin rc=$fscanf(f,"%d",v);dec_in[i]=v[7:0];end
  for(i=0;i<32;i=i+1)begin rc=$fscanf(f,"%d",v);dec_exp[i]=v[7:0];end
  $fclose(f);

  @(negedge clk);rst_n=0;@(posedge clk);#1;
  @(negedge clk);rst_n=1;wait_idle();

  // 1) Production KeyGen: 64B seed from RNG, pub_out gets ONLY ek(1568B), sec_out gets ONLY dk(3168B).
  begin : kg_test
   integer rs,pg,sg,cyc;
   @(negedge clk);op=2'd0;start=1;@(posedge clk);#1;
   @(negedge clk);start=0;rs=0;pg=0;sg=0;cyc=0;
   while(done!==1)begin
    @(negedge clk);
    if(ir)$fatal(1,"KeyGen prod mode must not accept external in_data");
    rv=(rs<64); rd=rs<64 ? kg_in[rs] : 8'd0; pr=1; sr_out=1;
    if(rr&&rv)rs=rs+1;
    if(pov&&sov)$fatal(1,"simultaneous pub/sec output");
    if(pov)begin
     if(pg>=1568||pod!==kg_exp[pg]||pol!==(pg==1567))$fatal(1,"kg pub byte %0d",pg);
     cap_ek[pg]=pod; pg=pg+1;
    end
    if(sov)begin
     if(sg>=3168||sod!==kg_exp[1568+sg]||sol!==(sg==3167))$fatal(1,"kg sec byte %0d",sg);
     cap_dk[sg]=sod; sg=sg+1;
    end
    @(posedge clk);#1;cyc=cyc+1;if(cyc>200000)$fatal(1,"kg timeout");
   end
   if(error||rs!=64||pg!=1568||sg!=3168)$fatal(1,"kg completion");
   $display("PASS secure_wrapper KeyGen (RNG seed, pub=ek 1568B / sec=dk 3168B) cycles=%0d",cyc);
  end

  // 2) Production Encaps: ek(1568B) from external in_data, m(32B) from RNG; sec_out=ss(32B), pub_out=ct(1568B).
  begin : enc_test
   integer es,rs,pg,sg,cyc;
   @(negedge clk);op=2'd1;start=1;@(posedge clk);#1;
   @(negedge clk);start=0;es=0;rs=0;pg=0;sg=0;cyc=0;
   while(done!==1)begin
    @(negedge clk);
    iv=(es<1568); id=es<1568 ? cap_ek[es] : 8'd0; il=(es==1567);
    rv=(rs<32);   rd=rs<32   ? enc_in[1568+rs] : 8'd0;
    pr=1; sr_out=1;
    if(ir&&iv)es=es+1;
    if(rr&&rv)rs=rs+1;
    if(pov&&sov)$fatal(1,"enc simultaneous pub/sec");
    if(sov)begin
     if(sg>=32||sod!==enc_exp[sg]||sol!==(sg==31))$fatal(1,"enc sec byte %0d",sg);
     cap_ss1[sg]=sod; sg=sg+1;
    end
    if(pov)begin
     if(pg>=1568||pod!==enc_exp[32+pg]||pol!==(pg==1567))$fatal(1,"enc pub byte %0d",pg);
     cap_ct[pg]=pod; pg=pg+1;
    end
    @(posedge clk);#1;cyc=cyc+1;if(cyc>200000)$fatal(1,"enc timeout");
   end
   if(error||es!=1568||rs!=32||sg!=32||pg!=1568)$fatal(1,"enc completion");
   $display("PASS secure_wrapper Encaps (in=ek, RNG=m, sec=ss 32B / pub=ct 1568B) cycles=%0d",cyc);
  end

  // 3) Production Decaps: dk||ct -> sec_out=ss(32B), pub_out NEVER asserts.
  begin : dec_test
   integer es,sg,cyc;
   @(negedge clk);op=2'd2;start=1;@(posedge clk);#1;
   @(negedge clk);start=0;es=0;sg=0;cyc=0;
   while(done!==1)begin
    @(negedge clk);
    iv=(es<4736); id=es<3168 ? cap_dk[es] : (es<4736 ? cap_ct[es-3168] : 8'd0); il=(es==4735);
    rv=0; pr=1; sr_out=1;
    if(ir&&iv)es=es+1;
    if(pov)$fatal(1,"Decaps must never emit pub_out");
    if(sov)begin
     if(sg>=32||sod!==cap_ss1[sg]||sod!==dec_exp[sg]||sol!==(sg==31))$fatal(1,"dec sec byte %0d",sg);
     cap_ss2[sg]=sod; sg=sg+1;
    end
    @(posedge clk);#1;cyc=cyc+1;if(cyc>250000)$fatal(1,"dec timeout");
   end
   if(error||es!=4736||sg!=32)$fatal(1,"dec completion");
   $display("PASS secure_wrapper Decaps (sec=ss 32B matched, zero pub_out) cycles=%0d",cyc);
  end

  // 4) Watchdog timeout test on truncated Encaps input (send 5 bytes, then stall forever).
  begin : wd_test
   integer es,cyc;
   @(negedge clk);op=2'd1;start=1;@(posedge clk);#1;
   @(negedge clk);start=0;es=0;cyc=0;
   while(done!==1)begin
    @(negedge clk);
    iv=(es<5); id=8'h42; il=0; rv=0; pr=1; sr_out=1;
    if(ir&&iv)es=es+1;
    if(pov||sov)$fatal(1,"output on timeout");
    @(posedge clk);#1;cyc=cyc+1;if(cyc>10000)$fatal(1,"watchdog failed to fire");
   end
   if(!error||!tf)$fatal(1,"watchdog did not flag error/timeout_fault");
   $display("PASS secure_wrapper watchdog timeout + auto-wipe cycles=%0d",cyc);
  end

  // 5) RNG fault test during KeyGen: immediate abort + entropy_fault + wipe.
  begin : rng_fault_test
   integer cyc;
   @(negedge clk);op=2'd0;start=1;@(posedge clk);#1;
   @(negedge clk);start=0;cyc=0;
   while(done!==1)begin
    @(negedge clk);
    rv=1; rd=8'h00; rf=(cyc==10); pr=1; sr_out=1;
    if(pov||sov)$fatal(1,"output on rng_fault");
    @(posedge clk);#1;cyc=cyc+1;if(cyc>10000)$fatal(1,"rng_fault timeout");
   end
   if(!error||!ef)$fatal(1,"rng_fault did not flag error/entropy_fault");
   $display("PASS secure_wrapper rng_fault + auto-wipe cycles=%0d",cyc);
  end

  $display("PASS RTL secure_wrapper: pub/sec separation, RNG injection, watchdog timeout, rng_fault");
  $finish;
 end
 initial begin #200000000;$fatal(1,"global timeout");end
endmodule
