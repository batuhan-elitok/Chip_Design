//======================================================================
//
// uart_tx.v
// ---------
// Simple 8N1 UART transmitter. Pulse tx_start for one cycle while
// tx_busy is low to send tx_data; tx_busy stays high until the stop
// bit has been driven.
//
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module uart_tx #(
                 parameter integer CLKS_PER_BIT = 868   // 100 MHz / 115200
                )
                (
                 input  wire       clk,
                 input  wire       rst,        // synchronous, active high

                 input  wire       tx_start,
                 input  wire [7:0] tx_data,

                 output reg        tx,         // serial output (idle high)
                 output wire       tx_busy
                );

  localparam ST_IDLE  = 2'd0;
  localparam ST_START = 2'd1;
  localparam ST_DATA  = 2'd2;
  localparam ST_STOP  = 2'd3;

  reg [1:0]  state;
  reg [15:0] clk_cnt;
  reg [2:0]  bit_idx;
  reg [7:0]  shreg;

  assign tx_busy = (state != ST_IDLE);

  always @(posedge clk)
    begin
      if (rst)
        begin
          state   <= ST_IDLE;
          clk_cnt <= 16'd0;
          bit_idx <= 3'd0;
          shreg   <= 8'h0;
          tx      <= 1'b1;
        end
      else
        begin
          case (state)
            ST_IDLE:
              begin
                tx      <= 1'b1;
                clk_cnt <= 16'd0;
                bit_idx <= 3'd0;
                if (tx_start)
                  begin
                    shreg <= tx_data;
                    tx    <= 1'b0;      // start bit
                    state <= ST_START;
                  end
              end

            ST_START:
              if (clk_cnt == (CLKS_PER_BIT - 1))
                begin
                  clk_cnt <= 16'd0;
                  tx      <= shreg[0];
                  state   <= ST_DATA;
                end
              else
                clk_cnt <= clk_cnt + 16'd1;

            ST_DATA:
              if (clk_cnt == (CLKS_PER_BIT - 1))
                begin
                  clk_cnt <= 16'd0;
                  if (bit_idx == 3'd7)
                    begin
                      tx    <= 1'b1;    // stop bit
                      state <= ST_STOP;
                    end
                  else
                    begin
                      shreg   <= {1'b0, shreg[7:1]};
                      tx      <= shreg[1];
                      bit_idx <= bit_idx + 3'd1;
                    end
                end
              else
                clk_cnt <= clk_cnt + 16'd1;

            ST_STOP:
              if (clk_cnt == (CLKS_PER_BIT - 1))
                begin
                  clk_cnt <= 16'd0;
                  state   <= ST_IDLE;
                end
              else
                clk_cnt <= clk_cnt + 16'd1;

            default: state <= ST_IDLE;
          endcase
        end
    end

endmodule // uart_tx

`default_nettype wire

//======================================================================
// EOF uart_tx.v
//======================================================================
