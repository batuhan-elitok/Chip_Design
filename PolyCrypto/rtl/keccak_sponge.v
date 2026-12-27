`timescale 1ns/1ps
// SHA3-256/512, SHAKE128/256. Byte stream, explicit 32-bit byte lengths.
module keccak_sponge(
 input wire clk,rst_n,start, input wire [1:0] mode,
 input wire [31:0] msg_len,xof_len, output wire start_ready,busy,
 input wire in_valid, input wire [7:0] in_data, output wire in_ready,
 output wire out_valid, output wire [7:0] out_data, input wire out_ready,
 output reg done
);
 localparam IDLE=0,ABSORB=1,PAD=2,PERM=3,SQUEEZE=4;
 reg [2:0] state,resume;
 reg [1599:0] s; wire [1599:0] next_s;
 reg [7:0] pos,rate,suffix; reg [4:0] round_idx;
 reg [31:0] left_in,left_out;
 integer pad_i;
 wire [7:0] last_pos=rate-8'd1;
 keccak_round kr(s,round_idx,next_s);
 assign start_ready=state==IDLE;assign busy=state!=IDLE;
 assign in_ready=state==ABSORB;assign out_valid=state==SQUEEZE;
 assign out_data=out_valid?s[8*pos +: 8]:8'd0;
 always @(posedge clk)begin
  if(!rst_n)begin state<=IDLE;resume<=IDLE;s<=0;pos<=0;rate<=0;suffix<=0;round_idx<=0;left_in<=0;left_out<=0;done<=0;end
  else begin done<=0;
   case(state)
    IDLE:if(start)begin
     s<=0;pos<=0;left_in<=msg_len;
     case(mode)
      0:begin rate<=136;suffix<=6;left_out<=32;end
      1:begin rate<=72;suffix<=6;left_out<=64;end
      2:begin rate<=168;suffix<=31;left_out<=xof_len;end
      3:begin rate<=136;suffix<=31;left_out<=xof_len;end
     endcase
     state<=msg_len==0?PAD:ABSORB;
    end
    ABSORB:if(in_valid)begin
     s[8*pos +: 8]<=s[8*pos +: 8]^in_data;left_in<=left_in-1'b1;
     if(pos==rate-1)begin pos<=0;round_idx<=0;state<=PERM;resume<=left_in==1?PAD:ABSORB;end
     else begin pos<=pos+1'b1;if(left_in==1)state<=PAD;end
    end
    PAD:begin
     // Constant slices after loop unrolling; same-byte suffix and final bit combine.
     for(pad_i=0;pad_i<200;pad_i=pad_i+1) begin
      if(pos==pad_i[7:0]) s[8*pad_i +: 8]<=s[8*pad_i +: 8]^suffix^((pad_i[7:0]==last_pos)?8'h80:8'h00);
      else if(pad_i[7:0]==last_pos) s[8*pad_i +: 8]<=s[8*pad_i +: 8]^8'h80;
     end
     pos<=0;round_idx<=0;state<=PERM;resume<=SQUEEZE;
    end
    PERM:begin
     s<=next_s;
     if(round_idx==23)begin
      if(resume==SQUEEZE && left_out==0)begin state<=IDLE;done<=1;s<=0;end
      else state<=resume;
     end else round_idx<=round_idx+1'b1;
    end
    SQUEEZE:if(out_ready)begin
     left_out<=left_out-1'b1;
     if(left_out==1)begin state<=IDLE;done<=1;s<=0;pos<=0;end
     else if(pos==rate-1)begin pos<=0;round_idx<=0;state<=PERM;resume<=SQUEEZE;end
     else pos<=pos+1'b1;
    end
    default:begin state<=IDLE;s<=0;end
   endcase
  end
 end
endmodule
