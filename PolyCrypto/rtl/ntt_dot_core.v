`timescale 1ns/1ps
`default_nettype none
// ML-KEM-1024 (K=4) sum of K NTT-domain polynomial products backed by TDP BRAM
// and a 4-stage pipelined Barrett modular multiplier (100+ MHz Artix-7 timing target).
// Input order: vector index 0..K-1, then quadratic pair 0..127. Each beat has 4 residues.
module ntt_dot_core #(parameter integer IMPL=1, parameter integer RESET_SCRUB=0, parameter integer K=4)(
 input  wire        clk,rst_n,start,
 output wire        start_ready,busy,
 input  wire        in_valid,
 output wire        in_ready,
 input  wire [11:0] a0,a1,b0,b1,
 output wire        out_valid,
 input  wire        out_ready,
 output wire [11:0] out_data,
 output wire [7:0]  out_index,
 output reg         done,error
);
 localparam [2:0] IDLE=0,IN=1,EX=2,OUT_RD=3,OUT=4,WIPE=5,SCRUB=6;
 reg  [2:0]  state;
 reg  [3:0]  step;
 reg  [1:0]  vec;
 reg  [6:0]  pair;
 reg  [7:0]  idx;
 reg         bad;
 reg  [11:0] ar0,ar1,br0,br1,p00,p11,pg,p01,p10;
 wire [7:0]  even_addr={pair,1'b0},odd_addr={pair,1'b1};
 wire [11:0] gamma,m;
 reg  [11:0] ma,mb;
 wire        invalid=(a0>=12'd3329 || a1>=12'd3329 || b0>=12'd3329 || b1>=12'd3329);

 // Synchronous True Dual-Port BRAM (256 x 12-bit -> 1x RAMB18E1).
 reg         ram_en_a,ram_we_a,ram_en_b,ram_we_b;
 reg  [7:0]  ram_addr_a,ram_addr_b;
 reg  [11:0] ram_din_a,ram_din_b;
 wire [11:0] ram_dout_a,ram_dout_b;
 dp_bram_sync #(.DEPTH(256),.ADDR_W(8),.DATA_W(12)) ram(
  .clk(clk),
  .en_a(ram_en_a),.we_a(ram_we_a),.addr_a(ram_addr_a),.din_a(ram_din_a),.dout_a(ram_dout_a),
  .en_b(ram_en_b),.we_b(ram_we_b),.addr_b(ram_addr_b),.din_b(ram_din_b),.dout_b(ram_dout_b)
 );

 twiddle_rom rom(1'b1,pair,gamma);
 residue_mul_pipe #(.IMPL(IMPL)) reducer(.clk(clk),.rst_n(rst_n),.a(ma),.b(mb),.r(m));

 function [11:0] addq;
  input [11:0] x,y;
  reg [12:0] s;
  begin s={1'b0,x}+{1'b0,y}; addq=(s>=13'd3329) ? s-13'd3329 : s; end
 endfunction

 wire [11:0] acc0_eff=(vec==2'd0) ? 12'd0 : ram_dout_a;
 wire [11:0] acc1_eff=(vec==2'd0) ? 12'd0 : ram_dout_b;

 // Overlapped 4-stage pipeline schedule (11 EX cycles/pair):
 //   step 0: feed (ar1, br1)  -> p11 captured at step 4
 //   step 1: feed (ar0, br0)  -> p00 captured at step 5
 //   step 2: feed (ar0, br1)  -> p01 captured at step 6
 //   step 5: feed (p11, gamma)-> pg  captured at step 9
 //   step 6: feed (ar1, br0)  -> p10 arrives as m at step 10 (BRAM write)
 always @* begin
  ma=12'd0; mb=12'd0;
  if (state==EX) case (step)
   4'd0: begin ma=ar1; mb=br1; end
   4'd1: begin ma=ar0; mb=br0; end
   4'd2: begin ma=ar0; mb=br1; end
   4'd5: begin ma=p11; mb=gamma; end
   4'd6: begin ma=ar1; mb=br0; end
   default: ;
  endcase
 end

 always @* begin
  ram_en_a=0; ram_we_a=0; ram_addr_a=8'd0; ram_din_a=12'd0;
  ram_en_b=0; ram_we_b=0; ram_addr_b=8'd0; ram_din_b=12'd0;
  if (rst_n) begin
   case (state)
    SCRUB,WIPE: begin
     ram_en_a=1; ram_we_a=1; ram_addr_a=idx; ram_din_a=12'd0;
     ram_en_b=1; ram_we_b=0; ram_addr_b=8'd0; // clears ram_dout_b to 0 once addr 0 is wiped
    end
    IN: if (in_valid) begin
     ram_en_a=1; ram_addr_a=even_addr;
     ram_en_b=1; ram_addr_b=odd_addr;
    end
    EX: if (step==4'd11) begin
     ram_en_a=1; ram_we_a=1; ram_addr_a=even_addr; ram_din_a=addq(acc0_eff,addq(p00,pg));
     ram_en_b=1; ram_we_b=1; ram_addr_b=odd_addr;  ram_din_b=addq(acc1_eff,addq(p01,p10));
    end
    OUT_RD: begin
     ram_en_a=1; ram_addr_a=idx;
    end
    OUT: if (out_ready) begin
     ram_en_a=1; ram_we_a=1; ram_addr_a=idx; ram_din_a=12'd0;
    end
    default: ;
   endcase
  end
 end

 assign start_ready=(state==IDLE);
 assign busy=(state!=IDLE);
 assign in_ready=(state==IN);
 assign out_valid=(state==OUT);
 assign out_data=out_valid ? ram_dout_a : 12'd0;
 assign out_index=out_valid ? idx : 8'd0;

 always @(posedge clk) begin
  if (!rst_n) begin
   state<=RESET_SCRUB ? SCRUB : IDLE; step<=0; vec<=0; pair<=0; idx<=0; bad<=0;
   done<=0; error<=0; ar0<=0; ar1<=0; br0<=0; br1<=0; p00<=0; p11<=0; pg<=0; p01<=0; p10<=0;
  end else begin
   done<=0; error<=0;
   case (state)
    SCRUB: if (idx==8'd255) begin idx<=0; state<=IDLE; end else idx<=idx+1'b1;
    IDLE: if (start) begin state<=IN; step<=0; vec<=0; pair<=0; idx<=0; bad<=0; end
    IN: if (in_valid) begin
     ar0<=invalid ? 12'd0 : a0; ar1<=invalid ? 12'd0 : a1;
     br0<=invalid ? 12'd0 : b0; br1<=invalid ? 12'd0 : b1;
     bad<=bad|invalid; step<=0; state<=EX;
    end
    EX: begin
     case (step)
      4'd4: p11<=m;
      4'd5: p00<=m;
      4'd6: p01<=m;
      4'd9: pg<=m;
      4'd10: p10<=m;
      default: ;
     endcase
     if (step==4'd11) begin
      step<=0; state<=IN;
      if (pair==7'd127) begin
       pair<=0;
       if (vec==K-1) begin idx<=0; state<=bad ? WIPE : OUT_RD; end
       else vec<=vec+1'b1;
      end else pair<=pair+1'b1;
     end else step<=step+1'b1;
    end
    OUT_RD: state<=OUT;
    OUT: if (out_ready) begin
     if (idx==8'd255) begin state<=IDLE; done<=1; ar0<=0; ar1<=0; br0<=0; br1<=0; p00<=0; p11<=0; pg<=0; p01<=0; p10<=0; end
     else begin idx<=idx+1'b1; state<=OUT_RD; end
    end
    WIPE: if (idx==8'd255) begin state<=IDLE; done<=1; error<=1; ar0<=0; ar1<=0; br0<=0; br1<=0; p00<=0; p11<=0; pg<=0; p01<=0; p10<=0; end else idx<=idx+1'b1;
    default: begin state<=IDLE; done<=1; error<=1; end
   endcase
  end
 end
endmodule
`default_nettype wire
