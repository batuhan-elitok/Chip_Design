`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// prng_mask_gen — 128-bit deterministic LFSR + optional experimental ring oscillator
// Output is switching activity only; not a validated RNG or mask.
////////////////////////////////////////////////////////////////////////////////

module prng_mask_gen #(parameter USE_RING_OSC = 0) (
    input wire clk,
    input wire rst,
    output wire [127:0] mask_out
);

    // NOT: keep — sadece noise'a gidiyor diye synth silmesin
    (* keep = "true", dont_touch = "true" *) reg [127:0] lfsr_reg;
    wire feedback;
    wire trng_bit;
    generate if (USE_RING_OSC) begin : physical_experiment
        ring_oscillator ro (.clk(clk), .random_bit(trng_bit));
    end else begin : deterministic_noise
        assign trng_bit = 1'b0;
    end endgenerate

    assign feedback = lfsr_reg[127] ^ lfsr_reg[125] ^ lfsr_reg[100] ^ lfsr_reg[98] ^ trng_bit;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            lfsr_reg <= 128'hACE1_BDEF_1234_5678_9ABC_DEF0_1357_9BDF;
        end else begin
            lfsr_reg <= {lfsr_reg[126:0], feedback};
        end
    end

    assign mask_out = lfsr_reg;

endmodule
