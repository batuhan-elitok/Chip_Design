`timescale 1ns/1ps
`default_nettype none
// 256 coefficients per command. Width d=1..12; quantize applies only d<12.
// Separate byte/coeff channels. Pipelined DSP48E1 encode quantization and
// registered decode output for 100+ MHz Artix-7 timing closure.
module mlkem_codec(
 input  wire        clk,rst_n,start,decode,quantize,
 input  wire [3:0]  width,
 output wire        start_ready,busy,
 input  wire        coeff_in_valid,
 input  wire [11:0] coeff_in,
 output wire        coeff_in_ready,
 input  wire        byte_in_valid,
 input  wire [7:0]  byte_in,
 output wire        byte_in_ready,
 output wire        coeff_out_valid,
 output wire [11:0] coeff_out,
 input  wire        coeff_out_ready,
 output wire        byte_out_valid,
 output wire [7:0]  byte_out,
 input  wire        byte_out_ready,
 output reg         done,error
);
 reg        active,dec,quant,bad;
 reg [3:0]  d;
 reg [4:0]  bits;
 reg [23:0] bufreg;
 reg [8:0]  nc,nb; // 0..256 coeff, 0..384 bytes

 // Encode 3-stage quantize pipeline registers (breaks 2-DSP combinational chain)
 reg [1:0]  e_stage;
 reg        e_bad;
 reg [23:0] e_scaled, e_scaled2;
 reg [12:0] e_quo, e_quo2;
 reg [13:0] e_rem;

 // Decode registered output / quantize DSP pipeline registers
 reg        d_stage, d_out_valid;
 reg [23:0] d_expand;
 reg [11:0] d_out_data;

 wire [8:0]  target = {d, 5'b0};
 wire [11:0] mask   = (13'd1 << d) - 13'd1;
 wire [11:0] raw    = bufreg[11:0] & mask;
 wire [11:0] reduced = (raw >= 12'd3329) ? (raw - 12'd3329) : raw;

 // Stage 1 DSP: scaled * 5039 -> quotient
 wire [36:0] e_prod_w = {13'd0, e_scaled} * 37'd5039;
 // Stage 2 DSP: scaled2 - quo * 3329 -> remainder (0..6657)
 wire [25:0] e_rem_w  = {2'b0, e_scaled2} - ({13'd0, e_quo} * 26'd3329);
 // Stage 3 correction (13-bit add + mask)
 wire [12:0] e_corr_w = e_quo2 + {12'd0, (e_rem >= 14'd3329)};
 wire [11:0] e_pack_w = e_corr_w[11:0] & mask;

 wire invalid_coeff = (quant || d == 4'd12) ? (coeff_in >= 12'd3329) : (coeff_in > mask);

 assign start_ready     = !active;
 assign busy            = active;
 assign coeff_in_ready  = active && !dec && (e_stage == 2'd0) && (nc < 9'd256) && (bits < 5'd8);
 assign byte_out_valid  = active && !dec && (bits >= 5'd8);
 assign byte_out        = byte_out_valid ? bufreg[7:0] : 8'd0;
 assign byte_in_ready   = active && dec && !d_out_valid && !d_stage && (nb < target) && (bits < {1'b0, d});
 assign coeff_out_valid = active && dec && d_out_valid;
 assign coeff_out       = coeff_out_valid ? d_out_data : 12'd0;

 always @(posedge clk) begin
  if (!rst_n) begin
   active<=0; dec<=0; quant<=0; bad<=0; d<=4'd1; bits<=0; bufreg<=0; nc<=0; nb<=0; done<=0; error<=0;
   e_stage<=0; e_bad<=0; e_scaled<=0; e_scaled2<=0; e_quo<=0; e_quo2<=0; e_rem<=0;
   d_stage<=0; d_out_valid<=0; d_expand<=0; d_out_data<=0;
  end else begin
   done<=0; error<=0;
   if (!active) begin
    if (start) begin
     if (width < 4'd1 || width > 4'd12 || (quantize && width == 4'd12)) begin
      done<=1; error<=1;
     end else begin
      active<=1; dec<=decode; quant<=quantize; bad<=0; d<=width;
      bits<=0; bufreg<=0; nc<=0; nb<=0;
      e_stage<=0; e_bad<=0; e_scaled<=0; e_scaled2<=0; e_quo<=0; e_quo2<=0; e_rem<=0;
      d_stage<=0; d_out_valid<=0; d_expand<=0; d_out_data<=0;
     end
    end
   end else if (!dec) begin
    // Encode path
    if (byte_out_valid && byte_out_ready) begin
     bufreg <= bufreg >> 8;
     bits   <= bits - 5'd8;
     nb     <= nb + 9'd1;
     if (nb + 9'd1 == target) begin
      active<=0; done<=1; error<=bad; bufreg<=0; bits<=0;
      e_stage<=0; e_bad<=0; e_scaled<=0; e_scaled2<=0; e_quo<=0; e_quo2<=0; e_rem<=0;
     end
    end else if (e_stage != 2'd0) begin
     case (e_stage)
      2'd1: begin
       e_scaled2 <= e_scaled;
       e_quo     <= e_prod_w[36:24];
       e_stage   <= 2'd2;
      end
      2'd2: begin
       e_quo2  <= e_quo;
       e_rem   <= e_rem_w[13:0];
       e_stage <= 2'd3;
      end
      default: begin
       bufreg  <= bufreg | ({12'd0, (e_bad ? 12'd0 : e_pack_w)} << bits);
       bits    <= bits + {1'b0, d};
       nc      <= nc + 9'd1;
       bad     <= bad || e_bad;
       e_stage <= 2'd0;
      end
     endcase
    end else if (coeff_in_ready && coeff_in_valid) begin
     if (quant) begin
      e_scaled <= ({12'd0, coeff_in} << d) + 24'd1664;
      e_bad    <= invalid_coeff;
      e_stage  <= 2'd1;
     end else begin
      bufreg <= bufreg | ({12'd0, (invalid_coeff ? 12'd0 : (coeff_in & mask))} << bits);
      bits   <= bits + {1'b0, d};
      nc     <= nc + 9'd1;
      bad    <= bad || invalid_coeff;
     end
    end
   end else begin
    // Decode path
    if (d_out_valid) begin
     if (coeff_out_ready) begin
      d_out_valid <= 1'b0;
      nc          <= nc + 9'd1;
      if (nc == 9'd255) begin
       active<=0; done<=1; error<=bad; bufreg<=0; bits<=0;
       d_stage<=0; d_expand<=0; d_out_data<=0;
      end
     end
    end else if (d_stage) begin
     d_out_data  <= d_expand[23:0] >> d;
     d_out_valid <= 1'b1;
     d_stage     <= 1'b0;
    end else if (bits >= {1'b0, d}) begin
     bufreg <= bufreg >> d;
     bits   <= bits - {1'b0, d};
     if (quant) begin
      d_expand <= ({12'd0, raw} * 24'd3329) + (24'd1 << (d - 4'd1));
      d_stage  <= 1'b1;
     end else begin
      d_out_data  <= (d == 4'd12) ? reduced : raw;
      bad         <= bad || (d == 4'd12 && raw >= 12'd3329);
      d_out_valid <= 1'b1;
     end
    end else if (byte_in_ready && byte_in_valid) begin
     bufreg <= bufreg | ({16'd0, byte_in} << bits);
     bits   <= bits + 5'd8;
     nb     <= nb + 9'd1;
    end
   end
  end
 end
endmodule
`default_nettype wire
