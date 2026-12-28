`timescale 1ns/1ps
`default_nettype none
// Digilent Basys 3 (Artix-7 xc7a35tcpg236-1) Board Top-Level Wrapper
// for NIST FIPS 204 ML-DSA-87 over 115,200 baud USB-UART.
//
// Board Controls & Indicators:
//   clk       (W5)  : 100 MHz system clock
//   btnC      (U18) : Synchronous reset (active-high button)
//   btnU      (T18) : Hardware Panic Zeroize (8,192-cyc parallel BRAM + Keccak wipe)
//   RsRx      (B18) : USB-UART RX (from PC)
//   RsTx      (A18) : USB-UART TX (to PC)
//   led[0]          : ~1.5 Hz heartbeat (100 MHz clock alive)
//   led[1]          : ML-DSA-87 core ready
//   led[2]          : ML-DSA-87 core busy
//   led[3]          : Core zeroized flag
//   led[4]          : Last Verify VALID
//   led[5]          : Last Verify INVALID (tamper alert)
//   led[6]          : Fault / RX FIFO overflow indicator
//   led[7]          : RX FIFO non-empty
//   led[11:8]       : UART bridge FSM state
//   led[15:12]      : Last command low nibble
module mldsa87_basys3_top #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire        clk,
    input  wire        btnC,
    input  wire        btnU,
    input  wire        RsRx,
    output wire        RsTx,
    output wire [15:0] led
);
    reg rst_meta, rst_sync;
    reg zer_meta, zer_sync, zer_prev;

    always @(posedge clk) begin
        rst_meta <= btnC;
        rst_sync <= rst_meta;
        zer_meta <= btnU;
        zer_sync <= zer_meta;
        zer_prev <= zer_sync;
    end

    wire rst_n         = ~rst_sync;
    wire panic_zeroize = zer_sync & ~zer_prev;

    mldsa87_uart_top #(
        .CLKS_PER_BIT(CLKS_PER_BIT)
    ) u_uart_top (
        .clk           (clk),
        .rst_n         (rst_n),
        .panic_zeroize (panic_zeroize),
        .ext_rng_fault (1'b0),
        .uart_rx       (RsRx),
        .uart_tx       (RsTx),
        .status_leds   (led)
    );
endmodule
`default_nettype wire
