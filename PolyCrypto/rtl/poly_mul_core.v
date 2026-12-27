`timescale 1ns/1ps
// One NTT reused for A, B and inverse; one serial base-case multiplier.
module poly_mul_core #(parameter integer IMPL=1)(
 input wire clk,rst_n, load_valid, input wire [11:0] load_data,
 output wire load_ready, input wire start, output wire start_ready,
 output wire busy, output reg done,error,
 output wire out_valid, input wire out_ready, output wire [11:0] out_data,
 output wire [7:0] out_index
);
 localparam LOAD=0,FEED=1,LAUNCH=2,DRAIN=3,PRODUCT=4;
 reg [2:0] state; reg [9:0] count; reg [7:0] idx;
 reg [1:0] phase; reg bad; reg [6:0] pair_idx; reg [2:0] step;
 reg [11:0] a[0:255],b[0:255];
 reg [11:0] p00,p11,pg,p01;
 wire [7:0] e={pair_idx,1'b0},o={pair_idx,1'b1};
 wire [11:0] gamma,m; reg [11:0] ma,mb;
 wire nl,nr,nb,nd,ne,nv; wire [11:0] no; wire [7:0] ni;
 wire drdy=(state==DRAIN)&&(phase!=2 || out_ready);
 twiddle_rom gr(1'b1,pair_idx,gamma);
 residue_mul #(.IMPL(IMPL)) bm(ma,mb,m);
 function [11:0] addq;
 input [11:0] x,y; reg [12:0] sum;
 begin sum={1'b0,x}+{1'b0,y}; addq=(sum>=13'd3329)?sum-13'd3329:sum; end
 endfunction
 always @* begin
  ma=0;mb=0;
  if(state==PRODUCT) case(step)
   0: begin ma=a[e];mb=b[e];end
   1: begin ma=a[o];mb=b[o];end
   2: begin ma=p11;mb=gamma;end
   3: begin ma=a[e];mb=b[o];end
   4: begin ma=a[o];mb=b[e];end
   default: begin ma=0;mb=0;end
  endcase
 end
 ntt_core #(.IMPL(IMPL)) ntt(clk,rst_n,state==FEED,nl,phase==1?b[idx]:a[idx],
   state==LAUNCH,phase==2,nr,nb,nd,ne,nv,drdy,no,ni);
 assign load_ready=state==LOAD && count<10'd512;
 assign start_ready=state==LOAD && count==10'd512;
 assign busy=state!=LOAD;
 assign out_valid=state==DRAIN && phase==2 && nv;
 assign out_data=out_valid?no:12'd0;
 assign out_index=out_valid?ni:8'd0;
 always @(posedge clk) begin
  if(!rst_n) begin state<=LOAD;count<=0;idx<=0;phase<=0;bad<=0;pair_idx<=0;step<=0;done<=0;error<=0;p00<=0;p11<=0;pg<=0;p01<=0;end
  else begin
   done<=0;error<=0;
   if(ne && state==DRAIN) begin state<=LOAD;count<=0;bad<=0;done<=1;error<=1;end
   else case(state)
    LOAD: begin
     if(load_valid && load_ready) begin
      if(count[8]) b[count[7:0]]<=load_data;else a[count[7:0]]<=load_data;
      count<=count+1'b1;if(load_data>=12'd3329)bad<=1;
     end
     if(start && start_ready) begin
      if(bad) begin count<=0;bad<=0;done<=1;error<=1;end
      else begin phase<=0;idx<=0;state<=FEED;end
     end
    end
    FEED: if(nl) begin if(idx==255)state<=LAUNCH;else idx<=idx+1'b1;end
    LAUNCH: if(nr)state<=DRAIN;
    DRAIN: if(nv && drdy) begin
     if(phase==0)a[ni]<=no;else if(phase==1)b[ni]<=no;
     if(ni==255)begin
      if(phase==0)begin phase<=1;idx<=0;state<=FEED;end
      else if(phase==1)begin pair_idx<=0;step<=0;state<=PRODUCT;end
      else begin count<=0;bad<=0;state<=LOAD;done<=1;end
     end
    end
    PRODUCT: begin
     case(step)
      0:p00<=m;1:p11<=m;2:pg<=m;3:p01<=m;
      4:begin a[e]<=addq(p00,pg);a[o]<=addq(p01,m);end
      default: ;
     endcase
     if(step==4)begin step<=0;if(pair_idx==127)begin phase<=2;idx<=0;state<=FEED;end else pair_idx<=pair_idx+1'b1;end
     else step<=step+1'b1;
    end
    default:begin state<=LOAD;count<=0;bad<=0;error<=1;done<=1;end
   endcase
  end
 end
endmodule
