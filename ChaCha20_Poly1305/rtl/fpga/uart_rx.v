//======================================================================
//
// uart_rx.v
// ---------
// Simple 8N1 UART receiver. Samples the start bit at mid-bit and then
// every CLKS_PER_BIT afterwards. rx_valid is a one-cycle pulse at the
// end of the stop bit, with rx_data holding the received byte.
//
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module uart_rx #(
                 parameter integer CLKS_PER_BIT = 868   // 100 MHz / 115200
                )
                (
                 input  wire       clk,
                 input  wire       rst,        // synchronous, active high

                 input  wire       rx,         // async serial input

                 output reg  [7:0] rx_data,
                 output reg        rx_valid    // one-cycle strobe
                );

  localparam ST_IDLE  = 2'd0;
  localparam ST_START = 2'd1;
  localparam ST_DATA  = 2'd2;
  localparam ST_STOP  = 2'd3;

  reg [1:0]  state;
  reg [15:0] clk_cnt;
  reg [2:0]  bit_idx;
  reg [7:0]  shreg;

  // Two-flop synchroniser for the asynchronous rx pin.
  reg        rx_meta;
  reg        rx_sync;

  always @(posedge clk)
    begin
      rx_meta <= rx;
      rx_sync <= rx_meta;
    end

  always @(posedge clk)
    begin
      if (rst)
        begin
          state    <= ST_IDLE;
          clk_cnt  <= 16'd0;
          bit_idx  <= 3'd0;
          shreg    <= 8'h0;
          rx_data  <= 8'h0;
          rx_valid <= 1'b0;
        end
      else
        begin
          rx_valid <= 1'b0;

          case (state)
            ST_IDLE:
              begin
                clk_cnt <= 16'd0;
                bit_idx <= 3'd0;
                if (!rx_sync)          // falling edge -> start bit
                  state <= ST_START;
              end

            ST_START:
              // Sample the middle of the start bit; a glitch drops us back.
              if (clk_cnt == (CLKS_PER_BIT / 2))
                begin
                  clk_cnt <= 16'd0;
                  if (!rx_sync)
                    state <= ST_DATA;
                  else
                    state <= ST_IDLE;
                end
              else
                clk_cnt <= clk_cnt + 16'd1;

            ST_DATA:
              // One full bit period later we are in the middle of a data bit.
              if (clk_cnt == (CLKS_PER_BIT - 1))
                begin
                  clk_cnt <= 16'd0;
                  shreg   <= {rx_sync, shreg[7:1]};   // LSB first
                  if (bit_idx == 3'd7)
                    state <= ST_STOP;
                  else
                    bit_idx <= bit_idx + 3'd1;
                end
              else
                clk_cnt <= clk_cnt + 16'd1;

            ST_STOP:
              if (clk_cnt == (CLKS_PER_BIT - 1))
                begin
                  clk_cnt  <= 16'd0;
                  rx_data  <= shreg;
                  rx_valid <= 1'b1;
                  state    <= ST_IDLE;
                end
              else
                clk_cnt <= clk_cnt + 16'd1;

            default: state <= ST_IDLE;
          endcase
        end
    end

endmodule // uart_rx

`default_nettype wire

//======================================================================
// EOF uart_rx.v
//======================================================================
