`timescale 1ns/1ps
// ML-KEM-768: fixed 840-byte rejection budget or 128-byte CBD eta=2.
// No coefficients published before the entire input budget succeeds.
module mlkem_sampler #(parameter integer RESET_SCRUB=0)(
 input wire clk,rst_n,start,cbd,
 output wire start_ready,busy,
 input wire in_valid,input wire [7:0] in_data,output wire in_ready,
 output wire out_valid,output wire [11:0] out_data,output wire [7:0] out_index,
 input wire out_ready,output reg done,error
);
 localparam IDLE=0,READ=1,FIRST=2,SECOND=3,OUTPUT=4,WIPE=5,SCRUB=6;
 reg [2:0] state;
 reg mode;reg [9:0] remaining;reg [8:0] count;
 reg [1:0] pos;reg [7:0] lo,mid;
 reg [11:0] a,b;reg [7:0] index;
 reg [11:0] mem[0:255];
 wire [1:0] cbd_x0 = {1'b0, in_data[0]} + {1'b0, in_data[1]};
 wire [1:0] cbd_y0 = {1'b0, in_data[2]} + {1'b0, in_data[3]};
 wire [11:0] cbd_a = (cbd_x0 >= cbd_y0) ? ({10'd0, cbd_x0} - {10'd0, cbd_y0})
                                        : (12'd3329 + {10'd0, cbd_x0} - {10'd0, cbd_y0});
 wire [1:0] cbd_x1 = {1'b0, in_data[4]} + {1'b0, in_data[5]};
 wire [1:0] cbd_y1 = {1'b0, in_data[6]} + {1'b0, in_data[7]};
 wire [11:0] cbd_b = (cbd_x1 >= cbd_y1) ? ({10'd0, cbd_x1} - {10'd0, cbd_y1})
                                        : (12'd3329 + {10'd0, cbd_x1} - {10'd0, cbd_y1});
 wire take_a=(count<256)&&(a<3329);
 wire take_b=(count<256)&&(b<3329);
 wire [8:0] count_b=count+{8'd0,take_b};
 assign start_ready=state==IDLE;assign busy=state!=IDLE;
 assign in_ready=state==READ;assign out_valid=state==OUTPUT;
 assign out_index=out_valid?index:8'd0;assign out_data=out_valid?mem[index]:12'd0;
 always @(posedge clk) begin
  if(!rst_n)begin state<=RESET_SCRUB?SCRUB:IDLE;mode<=0;remaining<=0;count<=0;pos<=0;lo<=0;mid<=0;a<=0;b<=0;index<=0;done<=0;error<=0;end
  else begin done<=0;error<=0;
   case(state)
    SCRUB:begin mem[index]<=0;if(index==255)begin index<=0;state<=IDLE;end else index<=index+1'b1;end
    IDLE:if(start)begin mode<=cbd;remaining<=cbd?10'd128:10'd840;count<=0;pos<=0;lo<=0;mid<=0;a<=0;b<=0;index<=0;state<=READ;end
    READ:if(in_valid)begin
     remaining<=remaining-1'b1;
     if(count==256)begin if(remaining==1)begin index<=0;state<=OUTPUT;end end
     else if(mode)begin a<=cbd_a;b<=cbd_b;state<=FIRST;end
     else case(pos)
      0:begin lo<=in_data;pos<=1;end
      1:begin mid<=in_data;pos<=2;end
      2:begin a<={mid[3:0],lo};b<={in_data,mid[7:4]};pos<=0;lo<=0;mid<=0;state<=FIRST;end
      default:pos<=0;
     endcase
    end
    FIRST:begin if(take_a)begin mem[count[7:0]]<=a;count<=count+1'b1;end a<=0;state<=SECOND;end
    SECOND:begin
     if(take_b)begin mem[count[7:0]]<=b;count<=count_b;end b<=0;
     if(remaining==0)begin index<=0;if(count_b==256)state<=OUTPUT;else state<=WIPE;end
     else state<=READ;
    end
    OUTPUT:if(out_ready)begin mem[index]<=0;if(index==255)begin state<=IDLE;done<=1;count<=0;index<=0;end else index<=index+1'b1;end
    WIPE:begin mem[index]<=0;if(index==255)begin state<=IDLE;done<=1;error<=1;count<=0;index<=0;end else index<=index+1'b1;end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
