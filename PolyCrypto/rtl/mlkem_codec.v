`timescale 1ns/1ps
// 256 coefficients per command. Width d=1..12; quantize applies only d<12.
// Separate byte/coeff channels. Invalid inputs flag completion; streamed outputs
// must be staged by caller and discarded on error. Decode12 returns reduced value.
module mlkem_codec(
 input wire clk,rst_n,start,decode,quantize,input wire [3:0] width,
 output wire start_ready,busy,
 input wire coeff_in_valid,input wire [11:0] coeff_in,output wire coeff_in_ready,
 input wire byte_in_valid,input wire [7:0] byte_in,output wire byte_in_ready,
 output wire coeff_out_valid,output wire [11:0] coeff_out,input wire coeff_out_ready,
 output wire byte_out_valid,output wire [7:0] byte_out,input wire byte_out_ready,
 output reg done,error
);
 reg active,dec,quant,bad;
 reg [3:0] d;reg [4:0] bits;reg [23:0] bufreg;
 reg [8:0] nc,nb; // 0..256 coeff, 0..384 bytes
 wire [8:0] target={d,5'b0};
 wire [11:0] mask=(13'd1<<d)-1'b1;
 wire [11:0] raw=bufreg[11:0]&mask;
 wire [11:0] reduced=raw>=3329?raw-12'd3329:raw;
 // Reciprocal quotient estimate, then exact correction. x < 2^24.
 wire [23:0] scaled=({12'd0,coeff_in}<<d)+24'd1664;
 wire [36:0] product=scaled*13'd5039;
 wire [12:0] quo=product[36:24];
 wire [25:0] remn={2'b0,scaled}-quo*13'd3329;
 wire [12:0] corrected=quo+{12'd0,(remn>=3329)};
 wire [11:0] packed_coeff=quant?(corrected[11:0]&mask):(coeff_in&mask);
 wire [23:0] expand=raw*12'd3329+(24'd1<<(d-1'b1));
 wire [23:0] rounded=expand>>d;
 wire invalid_coeff=(quant||d==12)?(coeff_in>=3329):(coeff_in>mask);
 assign start_ready=!active;assign busy=active;
 assign coeff_in_ready=active&&!dec&&nc<256&&bits<8;
 assign byte_out_valid=active&&!dec&&bits>=8;
 assign byte_out=byte_out_valid?bufreg[7:0]:8'd0;
 assign byte_in_ready=active&&dec&&nb<target&&bits<d;
 assign coeff_out_valid=active&&dec&&bits>=d;
 assign coeff_out=coeff_out_valid?(quant?rounded[11:0]:(d==12?reduced:raw)):12'd0;
 always @(posedge clk)begin
  if(!rst_n)begin active<=0;dec<=0;quant<=0;bad<=0;d<=1;bits<=0;bufreg<=0;nc<=0;nb<=0;done<=0;error<=0;end
  else begin done<=0;error<=0;
   if(!active)begin
    if(start)begin
     if(width<1||width>12||(quantize&&width==12))begin done<=1;error<=1;end
     else begin active<=1;dec<=decode;quant<=quantize;bad<=0;d<=width;bits<=0;bufreg<=0;nc<=0;nb<=0;end
    end
   end else if(!dec)begin
    if(byte_out_valid&&byte_out_ready)begin
     bufreg<=bufreg>>8;bits<=bits-8;nb<=nb+1'b1;
     if(nb+1'b1==target)begin active<=0;done<=1;error<=bad;bufreg<=0;bits<=0;end
    end else if(coeff_in_ready&&coeff_in_valid)begin
     bufreg<=bufreg|({12'd0,(invalid_coeff?12'd0:packed_coeff)}<<bits);bits<=bits+d;nc<=nc+1'b1;bad<=bad||invalid_coeff;
    end
   end else begin
    if(coeff_out_valid&&coeff_out_ready)begin
     bufreg<=bufreg>>d;bits<=bits-d;nc<=nc+1'b1;bad<=bad||(d==12&&raw>=3329);
     if(nc==255)begin active<=0;done<=1;error<=bad||(d==12&&raw>=3329);bufreg<=0;bits<=0;end
    end else if(byte_in_ready&&byte_in_valid)begin
     bufreg<=bufreg|({16'd0,byte_in}<<bits);bits<=bits+8;nb<=nb+1'b1;
    end
   end
  end
 end
endmodule
