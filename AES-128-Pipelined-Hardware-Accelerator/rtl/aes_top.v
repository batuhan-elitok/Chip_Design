`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// aes_top — AES-128 şifreleme çekirdeği (FIPS-197)
//  1) Optional experimental switching activity (not validated SCA protection)
//  2) Key expand              → 11 tur anahtarı (rk0…rk10)
//  3) AddRoundKey + 10 tur    → pipelined SubBytes/ShiftRows/MixColumns
//  4) valid_out               → start’tan ~20 clock sonra ciphertext hazır
////////////////////////////////////////////////////////////////////////////////

module aes_top #(
    parameter ENABLE_NOISE = 0,
    parameter USE_RING_OSC = 0
) (
    input wire clk,
    input wire rst,
    input wire start,              // RISC-V'den gelen "Şifrelemeyi Başlat" sinyali
    input wire [127:0] plaintext,  // 4 adet 32-bit yazma ile birleştirilmiş 128-bit Veri
    input wire [127:0] key,        // RISC-V'den gelen 128-bit Şifre (Anahtar)
    
    output wire [127:0] ciphertext,
    output wire valid_out,
    output wire keys_ready         // NOT: Key expand ısınana kadar AXI girişini kilitlemek için
);

    // Optional experimental switching activity; not cryptographic masking.
    // Disabled by default to avoid power overhead and oscillator DRC issues.
    generate if (ENABLE_NOISE) begin : noise_experiment
        wire [127:0] current_mask;
        prng_mask_gen #(.USE_RING_OSC(USE_RING_OSC)) mask_generator (
            .clk(clk), .rst(rst), .mask_out(current_mask)
        );
        (* keep = "true", dont_touch = "true" *) reg [127:0] dummy_power_noise;
        (* keep = "true" *) wire noise_activity;
        assign noise_activity = ^{dummy_power_noise, current_mask};
        always @(posedge clk) begin
            if (rst) dummy_power_noise <= 128'h0;
            else dummy_power_noise <= current_mask ^ dummy_power_noise ^ {127'b0, noise_activity};
        end
    end endgenerate

    // -------------------------------------------------------------------------
    // 2. ANAHTAR ÜRETİMİ: 1 Anahtardan 10 Tur Anahtarı Çıkarma
    // -------------------------------------------------------------------------
    wire [127:0] round_keys [0:10]; 
    
    aes_key_expand key_expansion_inst (
        .clk(clk),
        .key_in(key),
        .round_key_0(round_keys[0]),
        .round_key_1(round_keys[1]),
        .round_key_2(round_keys[2]),
        .round_key_3(round_keys[3]),
        .round_key_4(round_keys[4]),
        .round_key_5(round_keys[5]),
        .round_key_6(round_keys[6]),
        .round_key_7(round_keys[7]),
        .round_key_8(round_keys[8]),
        .round_key_9(round_keys[9]),
        .round_key_10(round_keys[10])
    );

    // NOT: BRAM S-Box'lu key expand ~2 clk/tur → rk10 için ~22 clock.
    //      Key değişince sayaç sıfırlanır; keys_ready=0 iken start kabul edilmemeli.
    reg [4:0] key_warmup;
    reg [127:0] key_latched;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            key_warmup <= 5'd0;
            key_latched <= 128'h0;
        end else if (key != key_latched) begin
            key_warmup <= 5'd0;
            key_latched <= key;
        end else if (key_warmup != 5'd31) begin
            key_warmup <= key_warmup + 5'd1;
        end
    end

    assign keys_ready = !rst && (key == key_latched) && (key_warmup >= 5'd22); // NOT: BRAM key-expand ısınma payı
    
    // -------------------------------------------------------------------------
    // 3. İLK AŞAMA (AddRoundKey - Tur 0)
    // -------------------------------------------------------------------------
    // Standard unmasked AES datapath. Optional noise is electrically separate.
    wire [127:0] pre_round_state;
    assign pre_round_state = plaintext ^ round_keys[0];
    
    // -------------------------------------------------------------------------
    // 4. ŞİFRELEME FABRİKASI (10 Tur Pipelined AES)
    // -------------------------------------------------------------------------
    wire [127:0] round_states [0:10];
    assign round_states[0] = pre_round_state;
    
    genvar i;
    generate
        for (i = 0; i < 9; i = i + 1) begin : aes_rounds // İLK 9 TUR (Normal)
            aes_round #(
                .LAST_ROUND(0)
            ) round_inst (
                .clk(clk),
                .state_in(round_states[i]),
                .round_key(round_keys[i+1]),
                .state_out(round_states[i+1])
            );
        end
    endgenerate

    // 10. TUR ÖZEL (MixColumns Yok)
    aes_round #(
        .LAST_ROUND(1)
    ) round_10_inst (
        .clk(clk),
        .state_in(round_states[9]),
        .round_key(round_keys[10]),
        .state_out(round_states[10])
    );
    // -------------------------------------------------------------------------
    // 5. ÇIKIŞ VE İŞLEMCİYLE HABERLEŞME
    // -------------------------------------------------------------------------
    assign ciphertext = round_states[10];
    
    // Sistemi tekrar 10 tur x 2 = 20 Clock Cycle gecikmeye ayarladık!
    // Integration contract: hold key stable until all accepted blocks drain.
    // The wrapper enforces this; direct aes_top users must do so themselves.
    reg [19:0] valid_shift_reg;
    
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            valid_shift_reg <= 20'b0;
        end else begin
            valid_shift_reg <= {valid_shift_reg[18:0], (start && keys_ready)};
        end
    end
    
    assign valid_out = valid_shift_reg[19];
    
endmodule
