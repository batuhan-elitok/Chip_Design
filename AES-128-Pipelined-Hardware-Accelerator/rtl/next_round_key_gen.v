`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// next_round_key_gen — Bir tur anahtarından sonrakini üretir
// RotWord → SubWord (BRAM S-Box) → Rcon XOR → 4 word birleştirme
////////////////////////////////////////////////////////////////////////////////

module next_round_key_gen (
    input  wire         clk,       // NOT: BRAM S-Box senkron okuma için
    input  wire [127:0] key_in,    // Bir önceki turun anahtarı
    input  wire [7:0]   rcon,      // Bu tura özel Rcon (Round Constant) sabiti
    output wire [127:0] key_out    // Üretilen yeni tur anahtarı (1 clock sonra hizalı)
);

    // 128 biti 32 bitlik 4 kelimeye (Word) ayırıyoruz
    wire [31:0] w0, w1, w2, w3;
    assign {w0, w1, w2, w3} = key_in;

    // 1. ADIM: RotWord (Son kelimeyi 1 byte sola dairesel kaydır)
    wire [31:0] rot_w3 = {w3[23:0], w3[31:24]};

    // 2. ADIM: SubWord — BRAM tabanlı senkron S-Box (LUT yerine)
    // NOT: data_out, data_in'e göre 1 clock gecikmeli
    wire [7:0] sb0, sb1, sb2, sb3;
    sbox_bram s0 (.clk(clk), .data_in(rot_w3[31:24]), .data_out(sb0));
    sbox_bram s1 (.clk(clk), .data_in(rot_w3[23:16]), .data_out(sb1));
    sbox_bram s2 (.clk(clk), .data_in(rot_w3[15:8]),  .data_out(sb2));
    sbox_bram s3 (.clk(clk), .data_in(rot_w3[7:0]),   .data_out(sb3));

    // NOT: S-Box gecikmesine hizlamak için key/rcon bir clock kaydırılır
    reg [127:0] key_d;
    reg [7:0]   rcon_d;
    always @(posedge clk) begin
        key_d  <= key_in;
        rcon_d <= rcon;
    end

    wire [31:0] w0d, w1d, w2d, w3d;
    assign {w0d, w1d, w2d, w3d} = key_d;

    wire [31:0] sub_w3 = {sb0, sb1, sb2, sb3};

    // 3. ADIM: Yeni 4 kelimeyi oluştur (Rcon sabiti sadece ilk kelimeye XOR'lanır)
    wire [31:0] w4 = w0d ^ sub_w3 ^ {rcon_d, 24'b0};
    wire [31:0] w5 = w1d ^ w4;
    wire [31:0] w6 = w2d ^ w5;
    wire [31:0] w7 = w3d ^ w6;

    // Yeni 128 bitlik tur anahtarını çıkışa ver
    // NOT: key_in'e göre ~1 clock sonra geçerli (parent rk zinciri ile uyumlu)
    assign key_out = {w4, w5, w6, w7};

endmodule
