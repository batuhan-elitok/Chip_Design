`timescale 1ns/1ps
`default_nettype none
// Self-checking testbench for axis_dma_32to8 and axis_dma_8to32 with TKEEP & TLAST.
// Verifies byte-exact loopback for lengths: 1, 2, 3, 4, 32 (ML-KEM ss), 1568 (ML-KEM ek/ct),
// and 4627 (ML-DSA-87 sig -> final partial word tkeep = 4'b0111) under backpressure stalls.
module tb_axis_dma_adapter;
    reg         aclk = 1'b0;
    reg         aresetn = 1'b0;
    always #5 aclk = ~aclk;

    // 32-bit input -> 8-bit mid -> 32-bit output
    reg         in32_tvalid = 1'b0;
    reg  [31:0] in32_tdata  = 32'd0;
    reg  [3:0]  in32_tkeep  = 4'hF;
    reg         in32_tlast  = 1'b0;
    wire        in32_tready;

    wire        mid8_tvalid;
    wire [7:0]  mid8_tdata;
    wire        mid8_tlast;
    wire        mid8_tready;

    wire        out32_tvalid;
    wire [31:0] out32_tdata;
    wire [3:0]  out32_tkeep;
    wire        out32_tlast;
    reg         out32_tready = 1'b0;

    axis_dma_32to8 u_32to8 (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tvalid (in32_tvalid),
        .s_axis_tdata  (in32_tdata),
        .s_axis_tkeep  (in32_tkeep),
        .s_axis_tlast  (in32_tlast),
        .s_axis_tready (in32_tready),
        .m_axis_tvalid (mid8_tvalid),
        .m_axis_tdata  (mid8_tdata),
        .m_axis_tlast  (mid8_tlast),
        .m_axis_tready (mid8_tready)
    );

    axis_dma_8to32 u_8to32 (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tvalid (mid8_tvalid),
        .s_axis_tdata  (mid8_tdata),
        .s_axis_tlast  (mid8_tlast),
        .s_axis_tready (mid8_tready),
        .m_axis_tvalid (out32_tvalid),
        .m_axis_tdata  (out32_tdata),
        .m_axis_tkeep  (out32_tkeep),
        .m_axis_tlast  (out32_tlast),
        .m_axis_tready (out32_tready)
    );

    reg [7:0] tx_bytes [0:4639];
    reg [7:0] rx_bytes [0:4639];

    task run_frame;
        input integer nbytes;
        integer nwords, w_idx, rx_cnt, cyc, b;
        integer rem;
        reg [31:0] w;
        reg [3:0]  kp;
        reg        got_last;
        begin
            for (b = 0; b < nbytes; b = b + 1)
                tx_bytes[b] = ((b * 37 + nbytes) & 8'hFF);

            nwords   = (nbytes + 3) / 4;
            w_idx    = 0;
            rx_cnt   = 0;
            cyc      = 0;
            got_last = 1'b0;

            while (!got_last) begin
                @(negedge aclk);
                // Drive 32-bit input with valid bubbles every 5th cycle
                if (w_idx < nwords && ((cyc % 5) != 0)) begin
                    rem = nbytes - (w_idx * 4);
                    w   = 32'd0;
                    kp  = 4'b0000;
                    if (rem >= 1) begin w[7:0]   = tx_bytes[w_idx*4 + 0]; kp[0] = 1'b1; end
                    if (rem >= 2) begin w[15:8]  = tx_bytes[w_idx*4 + 1]; kp[1] = 1'b1; end
                    if (rem >= 3) begin w[23:16] = tx_bytes[w_idx*4 + 2]; kp[2] = 1'b1; end
                    if (rem >= 4) begin w[31:24] = tx_bytes[w_idx*4 + 3]; kp[3] = 1'b1; end
                    in32_tvalid = 1'b1;
                    in32_tdata  = w;
                    in32_tkeep  = kp;
                    in32_tlast  = (w_idx == nwords - 1);
                end else begin
                    in32_tvalid = 1'b0;
                    in32_tlast  = 1'b0;
                end

                // Drive output backpressure stalls every 3rd cycle
                out32_tready = ((cyc % 3) != 0);

                #1;
                if (in32_tvalid && in32_tready)
                    w_idx = w_idx + 1;

                if (out32_tvalid && out32_tready) begin
                    if (out32_tkeep[0]) begin rx_bytes[rx_cnt] = out32_tdata[7:0];   rx_cnt = rx_cnt + 1; end
                    if (out32_tkeep[1]) begin rx_bytes[rx_cnt] = out32_tdata[15:8];  rx_cnt = rx_cnt + 1; end
                    if (out32_tkeep[2]) begin rx_bytes[rx_cnt] = out32_tdata[23:16]; rx_cnt = rx_cnt + 1; end
                    if (out32_tkeep[3]) begin rx_bytes[rx_cnt] = out32_tdata[31:24]; rx_cnt = rx_cnt + 1; end
                    if (out32_tlast) begin
                        got_last = 1'b1;
                        if ((nbytes % 4) == 1 && out32_tkeep !== 4'b0001) begin $display("FAIL tkeep mod1=%b", out32_tkeep); $finish; end
                        if ((nbytes % 4) == 2 && out32_tkeep !== 4'b0011) begin $display("FAIL tkeep mod2=%b", out32_tkeep); $finish; end
                        if ((nbytes % 4) == 3 && out32_tkeep !== 4'b0111) begin $display("FAIL tkeep mod3=%b", out32_tkeep); $finish; end
                        if ((nbytes % 4) == 0 && out32_tkeep !== 4'b1111) begin $display("FAIL tkeep mod0=%b", out32_tkeep); $finish; end
                    end
                end
                @(posedge aclk);
                cyc = cyc + 1;
                if (cyc > 200000) begin
                    $display("FAIL tb_axis_dma_adapter: timeout on nbytes=%0d", nbytes);
                    $finish;
                end
            end

            @(negedge aclk);
            in32_tvalid  = 1'b0;
            out32_tready = 1'b0;

            if (rx_cnt != nbytes) begin
                $display("FAIL tb_axis_dma_adapter: len=%0d got=%0d", nbytes, rx_cnt);
                $finish;
            end
            for (b = 0; b < nbytes; b = b + 1) begin
                if (rx_bytes[b] !== tx_bytes[b]) begin
                    $display("FAIL tb_axis_dma_adapter: len=%0d byte[%0d] got=%02x exp=%02x", nbytes, b, rx_bytes[b], tx_bytes[b]);
                    $finish;
                end
            end
            $display("  PASS frame %0d bytes (tkeep/tlast + backpressure exact)", nbytes);
        end
    endtask

    initial begin
        repeat (4) @(posedge aclk);
        aresetn = 1'b1;
        repeat (2) @(posedge aclk);

        run_frame(1);
        run_frame(2);
        run_frame(3);
        run_frame(4);
        run_frame(32);    // ML-KEM ss
        run_frame(1568);  // ML-KEM ek/ct
        run_frame(4627);  // ML-DSA-87 sig (partial 3-byte final beat: tkeep=4'b0111)

        $display("PASS tb_axis_dma_adapter: 32-bit <-> 8-bit AXI-Stream DMA adapters verified!");
        $finish;
    end
endmodule
`default_nettype wire
