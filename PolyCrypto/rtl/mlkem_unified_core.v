`timescale 1ns/1ps
`default_nettype none
// ML-KEM-1024 unified deterministic core with synchronous True Dual-Port BRAM banks.
// Operation 0 KeyGen, 1 Encaps, 2 Decaps, 3 invalid. Byte streams use explicit last.
// Parent (8 KB bytes_ram + 2048x24b polys_ram) and opt-in leaf scrub run in parallel.
module mlkem_unified_core #(parameter integer IMPL=1)(
 input  wire       clk,rst_n,start,abort,
 input  wire [1:0] operation,
 output wire       start_ready,busy,
 input  wire       in_valid,
 input  wire [7:0] in_data,
 input  wire       in_last,
 output wire       in_ready,
 output wire       out_valid,
 output wire [7:0] out_data,
 output wire       out_last,
 input  wire       out_ready,
 output reg        done,error
);
 localparam [2:0] WIPE=0,IDLE=1,LOAD=2,FETCH=3,RUN=4,DRAIN=5,ROM_RD=6;
 localparam [3:0] COPY=1,SET=2,HASH=3,SAMPLE=4,NTT=5,DOT=6,ADD=7,ENCODE=8,END_OP=9,DECODE=10,SUB=11,COMPARE=12,SELECT=13;

 reg  [2:0]  state;
 reg  [7:0]  pc;
 reg  [1:0]  active_operation;
 wire [12:0] input_final=active_operation==0 ? 13'd63   : active_operation==1 ? 13'd1599 : 13'd4735;
 wire [12:0] output_final=active_operation==0 ? 13'd4735 : active_operation==1 ? 13'd1599 : 13'd31;
 wire [12:0] output_base=active_operation==0 ? 13'd192  : active_operation==1 ? 13'd1760 : 13'd6496;
 reg  [12:0] sent,received,wipe_idx;
 reg  [7:0]  diff;
 reg         mismatch;
 reg  [1:0]  sub_phase;
 reg  [11:0] even_buf;
 reg  [23:0] addsub_buf;
 reg         pending_done,pending_error,job_fault;

 wire [59:0] instr;
 mlkem_unified_rom rom(active_operation,pc,instr);
 reg  [59:0] instr_r;
 wire [3:0]  op=instr_r[59:56],mode=instr_r[55:52];
 wire [12:0] a=instr_r[51:39],b=instr_r[38:26],c=instr_r[25:13],n=instr_r[12:0];

 // First WIPE edge resets children; subsequent edges allow their scrub FSMs to run.
 wire child_rst_n=rst_n && !(state==WIPE && wipe_idx==0);
 wire hs,hi,ho,hd,ss,si,so,sd,se,ns,ni,no,nd,ne,ds,di,dout,dd,de,cs,ci,co,cd,ce,cbi,cco;
 wire [7:0]  hb,cb,sidx,nidx,didx;
 wire [11:0] sco,nco,dco,cq;

 wire job=(state==RUN),fetch=(state==FETCH);
 wire sample_job=(op==SAMPLE),hash_job=(op==HASH);
 wire hash_start=fetch && hs && (hash_job || (sample_job && ss));
 wire sample_start=hash_start && sample_job;
 wire [31:0] hlen={19'd0,n};
 wire [1:0]  hmode=sample_job ? (mode==1 ? 2'd3 : 2'd2) : mode[1:0];

 // Synchronous True Dual-Port BRAM #1: 8192 x 8-bit byte memory (2x RAMB36E1).
 reg         b_en_a,b_we_a,b_en_b,b_we_b;
 reg  [12:0] b_addr_a,b_addr_b;
 reg  [7:0]  b_din_a,b_din_b;
 wire [7:0]  b_dout_a,b_dout_b;
 dp_bram_sync #(.DEPTH(8192),.ADDR_W(13),.DATA_W(8)) bytes_ram(
  .clk(clk),
  .en_a(b_en_a),.we_a(b_we_a),.addr_a(b_addr_a),.din_a(b_din_a),.dout_a(b_dout_a),
  .en_b(b_en_b),.we_b(b_we_b),.addr_b(b_addr_b),.din_b(b_din_b),.dout_b(b_dout_b)
 );

 // Synchronous True Dual-Port BRAM #2: 2048 x 24-bit packed {odd,even} polys (2x RAMB36E1).
 reg         p_en_a,p_we_a,p_en_b,p_we_b;
 reg  [10:0] p_addr_a,p_addr_b;
 reg  [23:0] p_din_a,p_din_b;
 wire [23:0] p_dout_a,p_dout_b;
 dp_bram_sync #(.DEPTH(2048),.ADDR_W(11),.DATA_W(24)) polys_ram(
  .clk(clk),
  .en_a(p_en_a),.we_a(p_we_a),.addr_a(p_addr_a),.din_a(p_din_a),.dout_a(p_dout_a),
  .en_b(p_en_b),.we_b(p_we_b),.addr_b(p_addr_b),.din_b(p_din_b),.dout_b(p_dout_b)
 );

 // Child datapath feeds sourced directly from registered BRAM outputs.
 wire        hash_in=job && (sample_job||hash_job) && sent<n;
 wire [7:0]  hash_data=hash_in ? b_dout_a : 8'd0;
 wire        hash_ready=job && (hash_job || (sample_job && si));
 keccak_sponge sponge(.clk(clk),.rst_n(child_rst_n),.start(hash_start),.mode(hmode),.msg_len(hlen),
  .xof_len(hash_job ? 32'd32 : (mode==1 ? 32'd128 : 32'd840)),.start_ready(hs),.busy(),.in_valid(hash_in),.in_data(hash_data),.in_ready(hi),
  .out_valid(ho),.out_data(hb),.out_ready(hash_ready),.done(hd));

 mlkem_sampler #(.RESET_SCRUB(1)) sampler(.clk(clk),.rst_n(child_rst_n),.start(sample_start),.cbd(mode==1),.start_ready(ss),.busy(),
  .in_valid(job&&sample_job&&ho),.in_data(hb),.in_ready(si),.out_valid(so),.out_data(sco),.out_index(sidx),
  .out_ready(job&&sample_job),.done(sd),.error(se));

 wire        nload=job && op==NTT && sent<256;
 wire [11:0] ndata=nload ? (sent[0] ? p_dout_a[23:12] : p_dout_a[11:0]) : 12'd0;
 ntt_core #(.IMPL(IMPL),.RESET_SCRUB(1)) ntt(.clk(clk),.rst_n(child_rst_n),.load_valid(nload),.load_ready(ni),.load_data(ndata),
  .start(job&&op==NTT&&sent==256&&ns),.inverse(mode==1),.start_ready(ns),.busy(),.done(nd),.error(ne),
  .out_valid(no),.out_ready(job&&op==NTT),.out_data(nco),.out_index(nidx));

 wire        dot_in=job && op==DOT && sent<512;
 wire [11:0] a0=dot_in ? p_dout_a[11:0]  : 12'd0;
 wire [11:0] a1=dot_in ? p_dout_a[23:12] : 12'd0;
 wire [11:0] b0=dot_in ? p_dout_b[11:0]  : 12'd0;
 wire [11:0] b1=dot_in ? p_dout_b[23:12] : 12'd0;
 ntt_dot_core #(.IMPL(IMPL),.RESET_SCRUB(1),.K(4)) dot(.clk(clk),.rst_n(child_rst_n),.start(fetch&&op==DOT&&ds),.start_ready(ds),.busy(),
  .in_valid(dot_in),.in_ready(di),.a0(a0),.a1(a1),.b0(b0),.b1(b1),
  .out_valid(dout),.out_ready(job&&op==DOT),.out_data(dco),.out_index(didx),.done(dd),.error(de));

 wire        codec_in=job && op==ENCODE && sent<256;
 wire [11:0] codec_bytes={3'd0,mode,5'd0};
 wire        codec_decode=job && op==DECODE && sent<{1'b0,codec_bytes};
 wire [7:0]  cbd=codec_decode ? b_dout_a : 8'd0;
 wire [11:0] codec_data=codec_in ? (sent[0] ? p_dout_a[23:12] : p_dout_a[11:0]) : 12'd0;
 mlkem_codec codec(.clk(clk),.rst_n(child_rst_n),.start(fetch&&(op==ENCODE||op==DECODE)&&cs),.decode(op==DECODE),.quantize(n==1),.width(mode),
  .start_ready(cs),.busy(),.coeff_in_valid(codec_in),.coeff_in(codec_data),.coeff_in_ready(ci),
  .byte_in_valid(codec_decode),.byte_in(cbd),.byte_in_ready(cbi),.coeff_out_valid(cco),.coeff_out(cq),.coeff_out_ready(job&&op==DECODE),
  .byte_out_valid(co),.byte_out(cb),.byte_out_ready(job&&op==ENCODE),.done(cd),.error(ce));

 // Dual-lane (even + odd) modular ADD/SUB directly from 24-bit BRAM outputs.
 wire [12:0] sum_e={1'b0,p_dout_a[11:0]} +{1'b0,p_dout_b[11:0]};
 wire [12:0] sum_o={1'b0,p_dout_a[23:12]}+{1'b0,p_dout_b[23:12]};
 wire [11:0] sumq_e=(sum_e>=13'd3329) ? sum_e[11:0]-12'd3329 : sum_e[11:0];
 wire [11:0] sumq_o=(sum_o>=13'd3329) ? sum_o[11:0]-12'd3329 : sum_o[11:0];
 wire [12:0] sub_e={1'b0,p_dout_a[11:0]} +13'd3329-{1'b0,p_dout_b[11:0]};
 wire [12:0] sub_o={1'b0,p_dout_a[23:12]}+13'd3329-{1'b0,p_dout_b[23:12]};
 wire [11:0] subq_e=(sub_e>=13'd3329) ? sub_e[11:0]-12'd3329 : sub_e[11:0];
 wire [11:0] subq_o=(sub_o>=13'd3329) ? sub_o[11:0]-12'd3329 : sub_o[11:0];

 wire [7:0]  next_diff=job&&op==COMPARE ? (diff|(b_dout_a^b_dout_b)) : 8'd0;
 wire [7:0]  select_mask={8{mismatch}};
 wire [12:0] next_sent=sent+13'd1;
 wire [3:0]  next_row_slot=a[3:0]+{2'd0,next_sent[8:7]};
 wire [3:0]  next_vec_slot=b[3:0]+{2'd0,next_sent[8:7]};
 wire [6:0]  next_pair=sent[7:1]+7'd1;

 assign start_ready=state==IDLE && !abort && rst_n;
 assign busy=state!=IDLE;
 assign in_ready=state==LOAD && !abort && rst_n;
 assign out_valid=state==DRAIN && !abort && rst_n;
 assign out_data=out_valid ? b_dout_b : 8'd0;
 assign out_last=out_valid && (received==output_final);

 // Combinational BRAM port control: synchronous 1-cycle reads with zero async array reads.
 always @* begin
  b_en_a=0; b_we_a=0; b_addr_a=13'd0; b_din_a=8'd0;
  b_en_b=0; b_we_b=0; b_addr_b=13'd0; b_din_b=8'd0;
  p_en_a=0; p_we_a=0; p_addr_a=11'd0; p_din_a=24'd0;
  p_en_b=0; p_we_b=0; p_addr_b=11'd0; p_din_b=24'd0;

  if (rst_n && !(abort && state!=IDLE && state!=WIPE)) begin
   case (state)
    WIPE: begin
     b_en_a=1; b_we_a=1; b_addr_a=wipe_idx; b_din_a=8'd0;
     if (wipe_idx<13'd2048) begin p_en_a=1; p_we_a=1; p_addr_a=wipe_idx[10:0]; p_din_a=24'd0; end
    end
    LOAD: begin
     if (in_valid && in_ready && (in_last==(sent==input_final))) begin
      b_en_a=1; b_we_a=1; b_addr_a=sent; b_din_a=in_data;
     end
    end
    FETCH: begin
     case (op)
      COPY: begin b_en_a=1; b_addr_a=a; end
      COMPARE: begin b_en_a=1; b_addr_a=a; b_en_b=1; b_addr_b=b; end
      HASH,SAMPLE: if (hash_start) begin b_en_a=1; b_addr_a=a; end
      NTT: if (ni) begin p_en_a=1; p_addr_a={a[3:0],7'd0}; end
      DOT: if (ds) begin p_en_a=1; p_addr_a={a[3:0],7'd0}; p_en_b=1; p_addr_b={b[3:0],7'd0}; end
      ENCODE: if (cs) begin p_en_a=1; p_addr_a={a[3:0],7'd0}; end
      DECODE: if (cs) begin b_en_a=1; b_addr_a=a; end
      END_OP: begin b_en_b=1; b_addr_b=output_base; end
      default: ;
     endcase
    end
    RUN: begin
     case (op)
      COPY: begin
       b_en_b=1; b_we_b=1; b_addr_b=b+sent; b_din_b=b_dout_a;
       if (next_sent<n) begin b_en_a=1; b_addr_a=a+next_sent; end
      end
      SET: begin
       b_en_a=1; b_we_a=1; b_addr_a=a; b_din_a=b[7:0];
      end
      ADD,SUB: begin
       if (sub_phase==2'd0) begin
        p_en_a=1; p_addr_a={a[3:0],sent[6:0]};
        p_en_b=1; p_addr_b={b[3:0],sent[6:0]};
       end else if (sub_phase==2'd2) begin
        p_en_a=1; p_we_a=1; p_addr_a={c[3:0],sent[6:0]};
        p_din_a=addsub_buf;
       end
      end
      COMPARE: begin
       if (next_sent<n) begin
        b_en_a=1; b_addr_a=a+next_sent;
        b_en_b=1; b_addr_b=b+next_sent;
       end
      end
      SELECT: begin
       if (sub_phase==2'd0) begin
        b_en_a=1; b_addr_a=a+sent;
        b_en_b=1; b_addr_b=b+sent;
       end else begin
        b_en_a=1; b_we_a=1; b_addr_a=c+sent;
        b_din_a=(b_dout_a&~select_mask)|(b_dout_b&select_mask);
       end
      end
      HASH,SAMPLE: begin
       if (hash_in && hi && next_sent<n) begin b_en_a=1; b_addr_a=a+next_sent; end
       if (hash_job && ho && received<(mode==1 ? 13'd64 : 13'd32)) begin
        b_en_b=1; b_we_b=1; b_addr_b=b+received; b_din_b=hb;
       end
       if (sample_job && so && received<13'd256 && sidx==received[7:0] && sco<12'd3329 && received[0]) begin
        p_en_a=1; p_we_a=1; p_addr_a={b[3:0],sidx[7:1]}; p_din_a={sco,even_buf};
       end
      end
      NTT: begin
       if (nload && ni && sent[0] && next_sent<13'd256) begin
        p_en_a=1; p_addr_a={a[3:0],next_pair};
       end
       if (no && received<13'd256 && nidx==received[7:0] && nco<12'd3329 && received[0]) begin
        p_en_b=1; p_we_b=1; p_addr_b={b[3:0],nidx[7:1]}; p_din_b={nco,even_buf};
       end
      end
      DOT: begin
       if (dot_in && di && next_sent<13'd512) begin
        p_en_a=1; p_addr_a={next_row_slot,next_sent[6:0]};
        p_en_b=1; p_addr_b={next_vec_slot,next_sent[6:0]};
       end
       if (dout && received<13'd256 && didx==received[7:0] && dco<12'd3329 && received[0]) begin
        p_en_a=1; p_we_a=1; p_addr_a={c[3:0],didx[7:1]}; p_din_a={dco,even_buf};
       end
      end
      ENCODE: begin
       if (codec_in && ci && sent[0] && next_sent<13'd256) begin
        p_en_a=1; p_addr_a={a[3:0],next_pair};
       end
       if (co && received<{1'b0,codec_bytes}) begin
        b_en_b=1; b_we_b=1; b_addr_b=b+received; b_din_b=cb;
       end
      end
      DECODE: begin
       if (codec_decode && cbi && next_sent<{1'b0,codec_bytes}) begin
        b_en_a=1; b_addr_a=a+next_sent;
       end
       if (cco && received<13'd256 && cq<12'd3329 && received[0]) begin
        p_en_b=1; p_we_b=1; p_addr_b={b[3:0],received[7:1]}; p_din_b={cq,even_buf};
       end
      end
      default: ;
     endcase
    end
    DRAIN: begin
     if (out_ready && out_valid && received<output_final) begin
      b_en_b=1; b_addr_b=output_base+received+13'd1;
     end
    end
    default: ;
   endcase
  end
 end

 // Main synchronous FSM (no task-wrapped NBA for clean lint/synthesis).
 always @(posedge clk) begin
  if (!rst_n) begin
   state<=WIPE; active_operation<=0; pc<=0; instr_r<=60'd0; sent<=0; received<=0; wipe_idx<=0;
   pending_done<=0; pending_error<=0; job_fault<=0; diff<=0; mismatch<=0;
   sub_phase<=2'd0; even_buf<=0; addsub_buf<=24'd0; done<=0; error<=0;
  end else begin
   done<=0; error<=0;
   if (abort && state!=IDLE && state!=WIPE) begin
    state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1; sub_phase<=2'd0; even_buf<=0; addsub_buf<=24'd0; instr_r<=60'd0;
   end else case (state)
    WIPE: begin
     even_buf<=0; addsub_buf<=24'd0; sub_phase<=2'd0; instr_r<=60'd0;
     if (wipe_idx==13'd8191 && ni && ds && ss && hs && cs) begin
      state<=IDLE; done<=pending_done; error<=pending_done&&pending_error;
      pending_done<=0; pending_error<=0; active_operation<=0; pc<=0; sent<=0;
      received<=0; diff<=0; mismatch<=0; job_fault<=0;
     end else if (wipe_idx<13'd8191) begin
      wipe_idx<=wipe_idx+1'b1;
     end
    end
    IDLE: if (start && start_ready) begin
     active_operation<=operation; sent<=0; received<=0; pc<=0; sub_phase<=2'd0; even_buf<=0; addsub_buf<=24'd0;
     if (operation==2'd3) begin state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1; end
     else state<=LOAD;
    end
    LOAD: if (in_valid && in_ready) begin
     if (in_last!=(sent==input_final)) begin
      state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
     end else if (sent==input_final) begin
      state<=ROM_RD; sent<=0;
     end else begin
      sent<=sent+1'b1;
     end
    end
    ROM_RD: begin
     instr_r<=instr;
     state<=FETCH;
    end
    FETCH: begin
     sent<=0; received<=0; job_fault<=0; diff<=0; sub_phase<=2'd0; even_buf<=0; addsub_buf<=24'd0;
     case (op)
      COPY,SET,ADD,SUB,COMPARE,SELECT: state<=RUN;
      NTT: if (ni) state<=RUN;
      HASH,SAMPLE: if (hash_start) state<=RUN;
      DOT: if (ds) state<=RUN;
      ENCODE,DECODE: if (cs) state<=RUN;
      END_OP: state<=DRAIN;
      default: begin state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1; end
     endcase
    end
    RUN: case (op)
     COPY: begin
      if (next_sent==n) begin pc<=pc+1'b1; state<=ROM_RD; end
      else sent<=next_sent;
     end
     SET: begin pc<=pc+1'b1; state<=ROM_RD; end
     ADD,SUB: begin
      if (sub_phase==2'd0) sub_phase<=2'd1;
      else if (sub_phase==2'd1) begin
       addsub_buf<=(op==ADD) ? {sumq_o,sumq_e} : {subq_o,subq_e};
       sub_phase<=2'd2;
      end else begin
       sub_phase<=2'd0;
       if (sent==13'd127) begin pc<=pc+1'b1; state<=ROM_RD; end
       else sent<=next_sent;
      end
     end
     COMPARE: begin
      diff<=next_diff;
      if (next_sent==n) begin
       if (mode==4'd1) begin mismatch<=|next_diff; pc<=pc+1'b1; state<=ROM_RD; end
       else if (|next_diff) begin state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1; end
       else begin pc<=pc+1'b1; state<=ROM_RD; end
      end else sent<=next_sent;
     end
     SELECT: begin
      if (sub_phase==2'd0) sub_phase<=2'd1;
      else begin
       sub_phase<=2'd0;
       if (next_sent==n) begin pc<=pc+1'b1; state<=ROM_RD; end
       else sent<=next_sent;
      end
     end
     HASH,SAMPLE: begin
      if (hash_in && hi) sent<=next_sent;
      if (hash_job && ho) begin
       if (received>=(mode==1 ? 13'd64 : 13'd32)) job_fault<=1'b1;
       received<=received+1'b1;
      end
      if (sample_job && so) begin
       if (received>=13'd256 || sidx!=received[7:0] || sco>=12'd3329) job_fault<=1'b1;
       else if (!received[0]) even_buf<=sco;
       received<=received+1'b1;
      end
      if (hash_job && hd) begin
       if (job_fault || sent!=n || received!=(mode==1 ? 13'd64 : 13'd32)) begin
        state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
       end else begin pc<=pc+1'b1; state<=ROM_RD; end
      end
      if (sample_job && sd) begin
       if (job_fault || se || sent!=n || received!=13'd256) begin
        state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
       end else begin pc<=pc+1'b1; state<=ROM_RD; end
      end
     end
     NTT: begin
      if (nload && ni) sent<=next_sent;
      if (no) begin
       if (received>=13'd256 || nidx!=received[7:0] || nco>=12'd3329) job_fault<=1'b1;
       else if (!received[0]) even_buf<=nco;
       received<=received+1'b1;
      end
      if (nd) begin
       if (job_fault || ne || sent!=13'd256 || received!=13'd256) begin
        state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
       end else begin pc<=pc+1'b1; state<=ROM_RD; end
      end
     end
     DOT: begin
      if (dot_in && di) sent<=next_sent;
      if (dout) begin
       if (received>=13'd256 || didx!=received[7:0] || dco>=12'd3329) job_fault<=1'b1;
       else if (!received[0]) even_buf<=dco;
       received<=received+1'b1;
      end
      if (dd) begin
       if (job_fault || de || sent!=13'd512 || received!=13'd256) begin
        state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
       end else begin pc<=pc+1'b1; state<=ROM_RD; end
      end
     end
     ENCODE: begin
      if (codec_in && ci) sent<=next_sent;
      if (co) begin
       if (received>={1'b0,codec_bytes}) job_fault<=1'b1;
       received<=received+1'b1;
      end
      if (cd) begin
       if (job_fault || ce || sent!=13'd256 || received!={1'b0,codec_bytes}) begin
        state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
       end else begin pc<=pc+1'b1; state<=ROM_RD; end
      end
     end
     DECODE: begin
      if (codec_decode && cbi) sent<=next_sent;
      if (cco) begin
       if (received>=13'd256 || cq>=12'd3329) job_fault<=1'b1;
       else if (!received[0]) even_buf<=cq;
       received<=received+1'b1;
      end
      if (cd) begin
       if (job_fault || (ce && !(active_operation==2'd2 && mode==4'd12 && n==13'd2)) || sent!={1'b0,codec_bytes} || received!=13'd256) begin
        state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1;
       end else begin pc<=pc+1'b1; state<=ROM_RD; end
      end
     end
     default: begin state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1; end
    endcase
    DRAIN: if (out_ready && out_valid) begin
     if (received==output_final) begin state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=0; end
     else received<=received+1'b1;
    end
    default: begin state<=WIPE; wipe_idx<=0; pending_done<=1; pending_error<=1; end
   endcase
  end
 end
endmodule
`default_nettype wire
