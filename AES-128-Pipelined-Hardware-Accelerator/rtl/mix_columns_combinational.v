`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// mix_columns_combinational — AES MixColumns (GF(2^8), kombinasyonel)
////////////////////////////////////////////////////////////////////////////////

module mix_columns_combinational (
    input wire [127:0] data_in,
    output wire [127:0] data_out
);

    // Galois Field'da 2 ile çarpma fonksiyonu (xtime)
    function [7:0] gf_mul2;
        input [7:0] x;
        begin
            // Eğer en soldaki bit (MSB) 1 ise, sola kaydırıp 0x1b ile XOR'la. Değilse sadece sola kaydır.
            gf_mul2 = (x[7]) ? ((x << 1) ^ 8'h1b) : (x << 1);
        end
    endfunction

    // Galois Field'da 3 ile çarpma (2 ile çarpım + kendisi)
    function [7:0] gf_mul3;
        input [7:0] x;
        begin
            gf_mul3 = gf_mul2(x) ^ x;
        end
    endfunction

    // 128 biti 32 bitlik 4 sütuna ayırmak için genvar döngüsü kuruyoruz
    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : mix_col_loop
            wire [7:0] s0 = data_in[(i*32) + 31 : (i*32) + 24];
            wire [7:0] s1 = data_in[(i*32) + 23 : (i*32) + 16];
            wire [7:0] s2 = data_in[(i*32) + 15 : (i*32) + 8];
            wire [7:0] s3 = data_in[(i*32) + 7  : (i*32) + 0];

            // AES Standardındaki matris çarpımı kuralları
            assign data_out[(i*32) + 31 : (i*32) + 24] = gf_mul2(s0) ^ gf_mul3(s1) ^ s2          ^ s3;
            assign data_out[(i*32) + 23 : (i*32) + 16] = s0          ^ gf_mul2(s1) ^ gf_mul3(s2) ^ s3;
            assign data_out[(i*32) + 15 : (i*32) + 8]  = s0          ^ s1          ^ gf_mul2(s2) ^ gf_mul3(s3);
            assign data_out[(i*32) + 7  : (i*32) + 0]  = gf_mul3(s0) ^ s1          ^ s2          ^ gf_mul2(s3);
        end
    endgenerate

endmodule
