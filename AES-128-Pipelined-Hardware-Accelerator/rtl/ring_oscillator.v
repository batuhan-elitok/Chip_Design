`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// ring_oscillator — Experimental asynchronous oscillator; entropy unverified
// Simulation: deterministic toggle | FPGA: 3-LUT ring oscillator
////////////////////////////////////////////////////////////////////////////////

module ring_oscillator (
    input wire clk,
    output reg random_bit = 0 // X olmaması için başlangıç değeri sıfır
);
    // Simülasyon ortamında XSim'in çökmemesi ve X üretmemesi için 
    // şimdilik sadece 0-1 değişen basit bir sinyal üretiyoruz.
    //
    // NOT: Gerçek FPGA'de 3 kapılı halka osilatör (termik gürültü kaynağı).
    //      Simde kombinasyonel döngü simüle edilemez → ayrı yollar.

`ifndef SYNTHESIS
    // ---- SIMULASYON MODELİ ----
    // NOT: Deterministik toggle; not an entropy source
    always @(posedge clk) begin
        random_bit <= ~random_bit;
    end
`else
    // ---- FPGA / SENTEZ ----
    // NOT: A real board experiment may require explicit reviewed net-level DRC constraints.
    (* dont_touch = "true", keep = "true" *)
    wire ro_a, ro_b, ro_c;

    (* dont_touch = "true", keep = "true" *)
    LUT1 #(.INIT(2'b01)) u_inv0 (.O(ro_a), .I0(ro_c));
    (* dont_touch = "true", keep = "true" *)
    LUT1 #(.INIT(2'b01)) u_inv1 (.O(ro_b), .I0(ro_a));
    (* dont_touch = "true", keep = "true" *)
    LUT1 #(.INIT(2'b01)) u_inv2 (.O(ro_c), .I0(ro_b));

    // NOT: Asenkron RO'yu sistem clock'u ile örnekle (metastability risk remains; no entropy or health-test guarantee)
    (* async_reg = "true" *) reg sync_ff0 = 1'b0;
    (* async_reg = "true" *) reg sync_ff1 = 1'b0;

    always @(posedge clk) begin
        sync_ff0  <= ro_c;
        sync_ff1  <= sync_ff0;
        random_bit <= sync_ff1;
    end
`endif

endmodule
