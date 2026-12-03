`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// aes_key_expand — Anahtar genişletme (Key Schedule)
// Tek 128-bit key’den 11 tur anahtarı üretir; next_round_key_gen zinciri.
////////////////////////////////////////////////////////////////////////////////

module aes_key_expand (
    input wire clk,
    input wire [127:0] key_in,
    output wire [127:0] round_key_0, 
    output wire [127:0] round_key_1,
    output wire [127:0] round_key_2,
    output wire [127:0] round_key_3,
    output wire [127:0] round_key_4,
    output wire [127:0] round_key_5,
    output wire [127:0] round_key_6,
    output wire [127:0] round_key_7,
    output wire [127:0] round_key_8,
    output wire [127:0] round_key_9,
    output wire [127:0] round_key_10
);

    // Kilitlerimiz (Registerlar) - Her tur anahtarı donanımda güvenle tutulacak
    reg [127:0] rk0, rk1, rk2, rk3, rk4, rk5, rk6, rk7, rk8, rk9, rk10;
    
    // NOT: BRAM S-Box sonrası key_out 1 clk hizalı; parent her kenarda örnekler
    //      → her tur anahtarı ~2 clock'ta oturur (eskiden 1 idi)
    wire [127:0] nk1, nk2, nk3, nk4, nk5, nk6, nk7, nk8, nk9, nk10;

    // Kilitlerdeki veriyi sürekli olarak çıkışa ver
    assign round_key_0 = rk0; assign round_key_1 = rk1; assign round_key_2 = rk2;
    assign round_key_3 = rk3; assign round_key_4 = rk4; assign round_key_5 = rk5;
    assign round_key_6 = rk6; assign round_key_7 = rk7; assign round_key_8 = rk8;
    assign round_key_9 = rk9; assign round_key_10 = rk10;

    // Matematiksel işlemler (BRAM S-Box'lu senkron gen)
    next_round_key_gen gen1  (.clk(clk), .key_in(rk0), .rcon(8'h01), .key_out(nk1));
    next_round_key_gen gen2  (.clk(clk), .key_in(rk1), .rcon(8'h02), .key_out(nk2));
    next_round_key_gen gen3  (.clk(clk), .key_in(rk2), .rcon(8'h04), .key_out(nk3));
    next_round_key_gen gen4  (.clk(clk), .key_in(rk3), .rcon(8'h08), .key_out(nk4));
    next_round_key_gen gen5  (.clk(clk), .key_in(rk4), .rcon(8'h10), .key_out(nk5));
    next_round_key_gen gen6  (.clk(clk), .key_in(rk5), .rcon(8'h20), .key_out(nk6));
    next_round_key_gen gen7  (.clk(clk), .key_in(rk6), .rcon(8'h40), .key_out(nk7));
    next_round_key_gen gen8  (.clk(clk), .key_in(rk7), .rcon(8'h80), .key_out(nk8));
    next_round_key_gen gen9  (.clk(clk), .key_in(rk8), .rcon(8'h1b), .key_out(nk9));
    next_round_key_gen gen10 (.clk(clk), .key_in(rk9), .rcon(8'h36), .key_out(nk10));

    // Senkron (Clock'a bağlı) Pipelining Zinciri
    always @(posedge clk) begin
        rk0 <= key_in;
        rk1 <= nk1;
        rk2 <= nk2;
        rk3 <= nk3;
        rk4 <= nk4;
        rk5 <= nk5;
        rk6 <= nk6;
        rk7 <= nk7;
        rk8 <= nk8;
        rk9 <= nk9;
        rk10 <= nk10;
    end

endmodule
