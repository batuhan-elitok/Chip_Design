`timescale 1ns/1ps
`default_nettype none
// Compact iterative NIST FIPS 197 AES-256 forward cipher (encrypt-only).
// - 256-bit key, 128-bit block, 14 rounds (15 round keys RK[0..14])
// - On-the-fly key expansion (no 15x128 round-key mux), 15 clock cycles/block
// - Synchronous active-low rst_n and single-cycle zeroize wipe
module aes256_core (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         zeroize,
    input  wire         start,
    input  wire [255:0] key_in,
    input  wire [127:0] block_in,
    output wire         busy,
    output reg          done,
    output reg  [127:0] block_out
);
    reg         active;
    reg  [3:0]  round_cnt;   // 1..14
    reg  [7:0]  rcon_reg;    // 0x01, 0x02, ..., 0x40
    reg  [127:0] state_reg;
    reg  [127:0] rk_prev;    // RK[r-1] = w[4r-4 .. 4r-1]
    reg  [127:0] rk_curr;    // RK[r]   = w[4r   .. 4r+3]

    assign busy = active;

    // -------------------------------------------------------------------------
    // 1. Round Datapath: SubBytes -> ShiftRows -> MixColumns (rounds 1..13) -> AddRoundKey
    // -------------------------------------------------------------------------
    wire [127:0] sb_out;
    genvar bi;
    generate
        for (bi = 0; bi < 16; bi = bi + 1) begin : g_subbytes
            aes256_sbox u_sb (
                .in_byte (state_reg[bi*8 +: 8]),
                .out_byte(sb_out[bi*8 +: 8])
            );
        end
    endgenerate

    // ShiftRows (FIPS 197 column-major big-endian state)
    wire [127:0] sr_out;
    assign sr_out[127:96] = {sb_out[127:120], sb_out[87:80],  sb_out[47:40],   sb_out[7:0]};
    assign sr_out[95:64]  = {sb_out[95:88],   sb_out[55:48],  sb_out[15:8],    sb_out[103:96]};
    assign sr_out[63:32]  = {sb_out[63:56],   sb_out[23:16],  sb_out[111:104], sb_out[71:64]};
    assign sr_out[31:0]   = {sb_out[31:24],   sb_out[119:112],sb_out[79:72],   sb_out[39:32]};

    // MixColumns in GF(2^8), polynomial x^8 + x^4 + x^3 + x + 1 (0x1b)
    function [7:0] xtime;
        input [7:0] x;
        begin
            xtime = x[7] ? ({x[6:0], 1'b0} ^ 8'h1b) : {x[6:0], 1'b0};
        end
    endfunction

    function [7:0] mul3;
        input [7:0] x;
        begin
            mul3 = xtime(x) ^ x;
        end
    endfunction

    wire [127:0] mc_out;
    genvar ci;
    generate
        for (ci = 0; ci < 4; ci = ci + 1) begin : g_mixcol
            wire [7:0] s0 = sr_out[ci*32 + 24 +: 8];
            wire [7:0] s1 = sr_out[ci*32 + 16 +: 8];
            wire [7:0] s2 = sr_out[ci*32 + 8  +: 8];
            wire [7:0] s3 = sr_out[ci*32 + 0  +: 8];

            assign mc_out[ci*32 + 24 +: 8] = xtime(s0) ^ mul3(s1)  ^ s2        ^ s3;
            assign mc_out[ci*32 + 16 +: 8] = s0        ^ xtime(s1) ^ mul3(s2)  ^ s3;
            assign mc_out[ci*32 + 8  +: 8] = s0        ^ s1        ^ xtime(s2) ^ mul3(s3);
            assign mc_out[ci*32 + 0  +: 8] = mul3(s0)  ^ s1        ^ s2        ^ xtime(s3);
        end
    endgenerate

    wire         is_last_round = (round_cnt == 4'd14);
    wire [127:0] next_state    = (is_last_round ? sr_out : mc_out) ^ rk_curr;

    // -------------------------------------------------------------------------
    // 2. On-the-Fly AES-256 Key Expansion (FIPS 197 Section 5.2, Nk=8)
    //    Odd round_cnt (1,3..13) -> generating even RK (i mod 8 == 0): RotWord + SubWord + Rcon
    //    Even round_cnt (2,4..12) -> generating odd RK (i mod 8 == 4): SubWord only
    // -------------------------------------------------------------------------
    wire        use_rot_rcon = round_cnt[0];
    wire [31:0] last_word    = rk_curr[31:0];
    wire [31:0] ks_in_word   = use_rot_rcon ? {last_word[23:0], last_word[31:24]} : last_word;
    wire [31:0] ks_sub_word;

    aes256_sbox u_ks0 (.in_byte(ks_in_word[31:24]), .out_byte(ks_sub_word[31:24]));
    aes256_sbox u_ks1 (.in_byte(ks_in_word[23:16]), .out_byte(ks_sub_word[23:16]));
    aes256_sbox u_ks2 (.in_byte(ks_in_word[15:8]),  .out_byte(ks_sub_word[15:8]));
    aes256_sbox u_ks3 (.in_byte(ks_in_word[7:0]),   .out_byte(ks_sub_word[7:0]));

    wire [31:0] ks_temp = use_rot_rcon ? (ks_sub_word ^ {rcon_reg, 24'h000000}) : ks_sub_word;
    wire [31:0] nw0     = rk_prev[127:96] ^ ks_temp;
    wire [31:0] nw1     = rk_prev[95:64]  ^ nw0;
    wire [31:0] nw2     = rk_prev[63:32]  ^ nw1;
    wire [31:0] nw3     = rk_prev[31:0]   ^ nw2;
    wire [127:0] rk_next = {nw0, nw1, nw2, nw3};

    always @(posedge clk) begin
        if (!rst_n || zeroize) begin
            active    <= 1'b0;
            round_cnt <= 4'd0;
            rcon_reg  <= 8'h01;
            state_reg <= 128'd0;
            rk_prev   <= 128'd0;
            rk_curr   <= 128'd0;
            done      <= 1'b0;
            block_out <= 128'd0;
        end else begin
            done <= 1'b0;
            if (!active) begin
                if (start) begin
                    active    <= 1'b1;
                    round_cnt <= 4'd1;
                    rcon_reg  <= 8'h01;
                    state_reg <= block_in ^ key_in[255:128]; // Initial AddRoundKey (RK[0])
                    rk_prev   <= key_in[255:128];            // RK[0]
                    rk_curr   <= key_in[127:0];              // RK[1]
                end
            end else begin
                rk_prev <= rk_curr;
                rk_curr <= rk_next;
                if (use_rot_rcon) begin
                    rcon_reg <= {rcon_reg[6:0], 1'b0};
                end
                if (is_last_round) begin
                    block_out <= next_state;
                    done      <= 1'b1;
                    active    <= 1'b0;
                    round_cnt <= 4'd0;
                    state_reg <= 128'd0;
                    rk_prev   <= 128'd0;
                    rk_curr   <= 128'd0;
                end else begin
                    state_reg <= next_state;
                    round_cnt <= round_cnt + 4'd1;
                end
            end
        end
    end
endmodule
`default_nettype wire
