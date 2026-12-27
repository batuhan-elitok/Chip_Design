`timescale 1ns/1ps
// One existing sponge reused for SampleNTT (34 bytes) or PRF/CBD2 (33 bytes).
// Caller supplies seed||indices or seed||nonce in the exact required order.
module mlkem_seed_sampler(
 input wire clk,rst_n,start,cbd,output wire start_ready,busy,
 input wire in_valid,input wire [7:0] in_data,output wire in_ready,
 output wire out_valid,output wire [11:0] out_data,output wire [7:0] out_index,
 input wire out_ready,output wire done,error
);
 wire hs,sr,hbusy,sbusy,valid,ready;wire [7:0] data;
 wire launch=start&&start_ready;
 assign start_ready=hs&&sr;assign busy=hbusy||sbusy;
 keccak_sponge hash_core(.clk(clk),.rst_n(rst_n),.start(launch),.mode(cbd?2'd3:2'd2),
  .msg_len(cbd?32'd33:32'd34),.xof_len(cbd?32'd128:32'd840),.start_ready(hs),.busy(hbusy),
  .in_valid(in_valid),.in_data(in_data),.in_ready(in_ready),.out_valid(valid),.out_data(data),.out_ready(ready),.done());
 mlkem_sampler sampler(.clk(clk),.rst_n(rst_n),.start(launch),.cbd(cbd),.start_ready(sr),.busy(sbusy),
  .in_valid(valid),.in_data(data),.in_ready(ready),.out_valid(out_valid),.out_data(out_data),.out_index(out_index),.out_ready(out_ready),.done(done),.error(error));
endmodule
