`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// aes_round — Tek AES turu (2 clock latency)
// SubBytes → ShiftRows → MixColumns (son turda yok) → AddRoundKey
////////////////////////////////////////////////////////////////////////////////

module aes_round #(
    parameter LAST_ROUND = 0 // Varsayılan olarak 0 (Normal Tur)
) (
    input wire clk,
    input wire [127:0] state_in,
    input wire [127:0] round_key,
    output reg [127:0] state_out
);
    // NOT: Tur başına 2 clock = (S-Box FF) + (state_out FF) → 10 tur = 20 latency

    // 1. ADIM: SubBytes
    wire [127:0] subbytes_out;
    genvar i;
    generate
        for (i = 0; i < 16; i = i + 1) begin : sbox_loop
            sbox_bram sbox_inst (
                .clk(clk),
                .data_in(state_in[(i*8)+7 : i*8]),
                .data_out(subbytes_out[(i*8)+7 : i*8])
            );
        end
    endgenerate

    // 2. ADIM: ShiftRows (FIPS-197 Dikey Matris Kuralına Göre Çaprazlandı)
    wire [127:0] shiftrows_out;
    
    // Sütun 0 
    assign shiftrows_out[127:96] = {subbytes_out[127:120], subbytes_out[87:80], subbytes_out[47:40], subbytes_out[7:0]};
    // Sütun 1 
    assign shiftrows_out[95:64]  = {subbytes_out[95:88], subbytes_out[55:48], subbytes_out[15:8], subbytes_out[103:96]};
    // Sütun 2 
    assign shiftrows_out[63:32]  = {subbytes_out[63:56], subbytes_out[23:16], subbytes_out[111:104], subbytes_out[71:64]};
    // Sütun 3 
    assign shiftrows_out[31:0]   = {subbytes_out[31:24], subbytes_out[119:112], subbytes_out[79:72], subbytes_out[39:32]};

    // 3. ADIM: MixColumns
    wire [127:0] mixcolumns_out;
    mix_columns_combinational mc_inst (
        .data_in(shiftrows_out),
        .data_out(mixcolumns_out)
    );

    // 4. ADIM: AddRoundKey & Pipeline Kilidi
    wire [127:0] next_state;
    
    // FIPS Kuralı: Eğer bu son tursa (LAST_ROUND = 1), MixColumns'u pas geç!
    assign next_state = (LAST_ROUND == 1) ? shiftrows_out : mixcolumns_out;

    always @(posedge clk) begin
        state_out <= next_state ^ round_key;
    end

endmodule
