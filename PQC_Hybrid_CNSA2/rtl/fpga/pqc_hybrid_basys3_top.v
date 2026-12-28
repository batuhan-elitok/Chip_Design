`timescale 1ns/1ps
`default_nettype none
// Digilent Basys 3 (Artix-7 xc7a35tcpg236-1) Board Top-Level Wrapper
// for PQC Hybrid CNSA 2.0 (ML-KEM-1024 + AES-256-GCM) over 115,200 baud USB-UART.
//
// Board Controls & Indicators:
//   clk       (W5)  : 100 MHz system clock
//   btnC      (U18) : Synchronous reset (active-high button)
//   btnU      (T18) : Hardware Panic Zeroize (wipes all secret keys & BRAMs)
//   RsRx      (B18) : USB-UART RX (from PC)
//   RsTx      (A18) : USB-UART TX (to PC)
//   led[0]          : ~1.5 Hz heartbeat (100 MHz clock alive)
//   led[1]          : ML-KEM ready
//   led[2]          : ML-KEM busy
//   led[3]          : AES-256-GCM internal secret key loaded (ss from ML-KEM)
//   led[4]          : AES-256-GCM busy
//   led[5]          : Last GCM Decrypt AUTH_OK
//   led[6]          : Last GCM Decrypt AUTH_FAIL (tamper alert)
//   led[7]          : Fault indicator (KEM error / key_err / RX overflow)
//   led[11:8]       : UART bridge FSM state
//   led[15:12]      : Last received command nibble
module pqc_hybrid_basys3_top #(
    parameter integer IMPL         = 1,
    parameter integer CLKS_PER_BIT = 868,          // 100 MHz / 115200 baud
    parameter integer LOAD_TIMEOUT = 100_000_000   // 1.0 s @ 100 MHz
)(
    input  wire        clk,
    input  wire        btnC,
    input  wire        btnU,
    input  wire        RsRx,
    output wire        RsTx,
    output wire [15:0] led
);
    // Two-flop synchronizers for asynchronous board pushbuttons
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
    wire panic_zeroize = zer_sync & ~zer_prev; // rising-edge pulse on btnU

    pqc_hybrid_uart_top #(
        .IMPL        (IMPL),
        .CLKS_PER_BIT(CLKS_PER_BIT),
        .LOAD_TIMEOUT(LOAD_TIMEOUT)
    ) u_uart_top (
        .clk          (clk),
        .rst_n        (rst_n),
        .panic_zeroize(panic_zeroize),
        .uart_rx      (RsRx),
        .uart_tx      (RsTx),
        .status_leds  (led)
    );
endmodule
`default_nettype wire
