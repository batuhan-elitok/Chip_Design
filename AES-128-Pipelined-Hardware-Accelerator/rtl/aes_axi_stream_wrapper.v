`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// aes_axi_stream_wrapper — Üst kabuk (AXI-Stream ↔ AES çekirdek)
//  • Slave: düz metin alır (tvalid/tready)
//  • aes_top: 20-clk pipeline şifreleme
//  • BRAM FIFO + skid: çıkış backpressure (tready düşükken veri kaybolmaz)
//  • key_locked: yalnızca idle iken yeni anahtar kilitlenir
////////////////////////////////////////////////////////////////////////////////

module aes_axi_stream_wrapper #(
    parameter ENABLE_NOISE = 0,
    parameter USE_RING_OSC = 0
) (
    input wire aclk,          // AXI Clock
    input wire aresetn,       // AXI Reset (Aktif Düşük çalışır)
    
    // İşlemciden Gelen Şifre (Şimdilik sabit bir register üzerinden)
    input wire [127:0] key,

    // AXI-Stream SLAVE (Giriş - İşlemciden veya DMA'dan Veri Alma)
    input wire [127:0] s_axis_tdata,  // Şifrelenecek Düz Metin
    input wire s_axis_tvalid,         // "Verim hazır, alabilirsin" sinyali
    output wire s_axis_tready,        // "Müsaitim, veriyi gönder" sinyali

    // AXI-Stream MASTER (Çıkış - İşlemciye Şifreli Veri Gönderme)
    output wire [127:0] m_axis_tdata, // Çıkan Şifreli Metin
    output wire m_axis_tvalid,        // "Şifreledim, alabilirsin" sinyali
    input wire m_axis_tready,         // İşlemcinin "Müsaitim, gönder" sinyali

    // idle: no queued/in-flight blocks and the presented key is ready.
    output wire idle
);

    // AES çekirdek çıkışları
    wire [127:0] ciphertext_out;
    wire valid_out;
    wire keys_ready;

    // -------------------------------------------------------------------------
    // Çıkış FIFO (BRAM) — pipeline doluyken tüketici yavaş olsa bile tamponlar
    // NOT: bellek async reset'te olmamalı; yoksa Vivado REGISTER'a düşer (~4k FF).
    // -------------------------------------------------------------------------
    localparam integer FIFO_DEPTH = 32;
    localparam integer PTR_W = 5;

    (* ram_style = "block" *) reg [127:0] fifo_mem [0:FIFO_DEPTH-1];
    reg [PTR_W-1:0] wr_ptr, rd_ptr;
    reg [PTR_W:0]   count;
    reg [PTR_W:0]   inflight;

    reg [127:0] dout_r;
    reg         dout_valid;
    reg [127:0] key_locked;

    wire do_accept = s_axis_tvalid && s_axis_tready;
    wire do_push   = aresetn && valid_out;
    wire do_pop    = dout_valid && m_axis_tready;

    wire fifo_has_data = (count != 0);
    wire skid_room     = !dout_valid || m_axis_tready;
    wire do_rd         = aresetn && fifo_has_data && skid_room;

    wire [PTR_W:0] occupied = inflight + count + {{PTR_W{1'b0}}, dout_valid};
    wire space_ok = (occupied < 6'd32);

    wire drained = (inflight == 0) && (count == 0) && !dout_valid;
    wire key_matches = (key == key_locked);
    // A new external key immediately blocks new transfers. Old blocks drain
    // using key_locked; only then can the key schedule start changing.
    assign s_axis_tready = aresetn && key_matches && keys_ready && space_ok;
    assign idle = aresetn && key_matches && keys_ready && drained;

    // Anahtar kilidi: pipeline boşken (idle) dış key'i içeri al
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn)
            key_locked <= 128'h0;
        else if (drained && !key_matches)
            key_locked <= key;
    end
    
    // AES-128 çekirdek (10 tur × 2 clk = 20 latency)
    aes_top #(.ENABLE_NOISE(ENABLE_NOISE), .USE_RING_OSC(USE_RING_OSC)) my_aes_core (
        .clk(aclk),
        .rst(~aresetn),
        .start(do_accept),
        .plaintext(s_axis_tdata),
        .key(key_locked),
        .ciphertext(ciphertext_out),
        .valid_out(valid_out),
        .keys_ready(keys_ready)
    );

    // ---- BRAM bellek portları: SADECE sync clock, reset YOK ----
    always @(posedge aclk) begin
        if (do_push)
            fifo_mem[wr_ptr] <= ciphertext_out;
        if (do_rd)
            dout_r <= fifo_mem[rd_ptr];
    end

    // ---- Pointer / valid kontrolü (reset burada OK) ----
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            wr_ptr     <= {PTR_W{1'b0}};
            rd_ptr     <= {PTR_W{1'b0}};
            count      <= {(PTR_W+1){1'b0}};
            inflight   <= {(PTR_W+1){1'b0}};
            dout_valid <= 1'b0;
        end else begin
            inflight <= inflight + {{PTR_W{1'b0}}, do_accept} - {{PTR_W{1'b0}}, do_push};

            if (do_push)
                wr_ptr <= wr_ptr + 1'b1;

            if (do_rd) begin
                dout_valid <= 1'b1;
                rd_ptr     <= rd_ptr + 1'b1;
            end else if (do_pop) begin
                dout_valid <= 1'b0;
            end

            count <= count + {{PTR_W{1'b0}}, do_push} - {{PTR_W{1'b0}}, do_rd};
        end
    end

    assign m_axis_tdata  = dout_r;
    assign m_axis_tvalid = aresetn && dout_valid;

endmodule
