//======================================================================
//
// aead_basys3_top.v
// -----------------
// Board-level top for the Basys 3 (xc7a35tcpg236-1). It owns the clock
// generation and hands a single synchronous clock to aead_uart_top,
// which is otherwise pure logic and simulates on its own.
//
// Clock selection: the ChaCha quarter round chains two 32-bit adders and
// rotates in one cycle. An MMCM converts the 100 MHz board clock to the
// verified 75 MHz implementation target.
//
// Everything runs on the single 75 MHz domain, so the UART divisor is
// derived from it (75e6 / 115200 = 651, 0.03% baud error).
//
//======================================================================

`default_nettype none
`timescale 1ns/1ps

module aead_basys3_top (
                        input  wire        clk,     // W5, 100 MHz
                        input  wire        btnC,    // reset button
                        input  wire        RsRx,    // USB-UART receive
                        output wire        RsTx,    // USB-UART transmit
                        output wire [15:0] led
                       );

  localparam integer SYS_HZ = 75_000_000;
  localparam integer BAUD   = 115200;

  //----------------------------------------------------------------
  // 100 MHz -> 75 MHz.  VCO = 100 * 9 = 900 MHz (in the 600-1200 MHz
  // range for this speed grade), CLKOUT0 = 900 / 12 = 75 MHz.
  //----------------------------------------------------------------
  wire clk_in;
  wire clk_fb;
  wire clk_fb_buf;
  wire clk_sys_raw;
  wire clk_sys;
  wire locked;

  IBUF clk_ibuf (.I(clk), .O(clk_in));

  MMCME2_BASE #(
    .BANDWIDTH          ("OPTIMIZED"),
    .CLKIN1_PERIOD      (10.000),      // 100 MHz
    .DIVCLK_DIVIDE      (1),
    .CLKFBOUT_MULT_F    (9.000),       // VCO = 900 MHz
    .CLKOUT0_DIVIDE_F   (12.000),      // 75 MHz
    .CLKOUT0_DUTY_CYCLE (0.500),
    .CLKOUT0_PHASE      (0.000),
    .STARTUP_WAIT       ("FALSE")
  ) mmcm_inst (
    .CLKIN1   (clk_in),
    .CLKFBIN  (clk_fb_buf),
    .CLKFBOUT (clk_fb),
    .CLKFBOUTB(),
    .CLKOUT0  (clk_sys_raw),
    .CLKOUT0B (),
    .CLKOUT1  (), .CLKOUT1B(),
    .CLKOUT2  (), .CLKOUT2B(),
    .CLKOUT3  (), .CLKOUT3B(),
    .CLKOUT4  (),
    .CLKOUT5  (),
    .CLKOUT6  (),
    .LOCKED   (locked),
    .PWRDWN   (1'b0),
    .RST      (1'b0)
  );

  BUFG fb_bufg  (.I(clk_fb),      .O(clk_fb_buf));
  BUFG sys_bufg (.I(clk_sys_raw), .O(clk_sys));

  //----------------------------------------------------------------
  // Hold the design in reset until the MMCM has locked. aead_uart_top
  // synchronises this input itself and also has a power-on reset.
  //----------------------------------------------------------------
  wire rst_req = btnC | ~locked;

  aead_uart_top #(
    .CLK_HZ(SYS_HZ),
    .BAUD(BAUD),
    .MAX_AAD_BYTES(256),
    .MAX_DAT_BYTES(1024)
  ) core_inst (
    .clk(clk_sys),
    .btnC(rst_req),
    .RsRx(RsRx),
    .RsTx(RsTx),
    .led(led)
  );

endmodule // aead_basys3_top

`default_nettype wire

//======================================================================
// EOF aead_basys3_top.v
//======================================================================
