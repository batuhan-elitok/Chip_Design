`timescale 1ns/1ps
`default_nettype none
// Synthesizable 32-bit <-> 8-bit AXI4-Stream DMA Width Adapters with TKEEP & TLAST support.
// Enables direct connection of 8-bit PQC cores (PolyCrypto ML-KEM-1024, ML-DSA-87) to standard
// 32-bit AXI DMA / MicroBlaze / RISC-V SoC data buses without losing non-word-aligned lengths
// (e.g. ML-DSA-87 4627-byte signatures ending with tkeep = 4'b0111).

module axis_dma_32to8 (
    input  wire        aclk,
    input  wire        aresetn,

    // 32-bit AXI4-Stream Slave (from DMA MM2S)
    input  wire        s_axis_tvalid,
    input  wire [31:0] s_axis_tdata,
    input  wire [3:0]  s_axis_tkeep,
    input  wire        s_axis_tlast,
    output wire        s_axis_tready,

    // 8-bit AXI4-Stream Master (to PQC core)
    output wire        m_axis_tvalid,
    output wire [7:0]  m_axis_tdata,
    output wire        m_axis_tlast,
    input  wire        m_axis_tready
);
    reg        buf_valid;
    reg [31:0] buf_data;
    reg [3:0]  buf_keep;
    reg        buf_last;
    reg [1:0]  lane;

    wire [1:0] last_lane = buf_keep[3] ? 2'd3 :
                           buf_keep[2] ? 2'd2 :
                           buf_keep[1] ? 2'd1 : 2'd0;

    wire lane_is_final = (lane == last_lane);

    assign s_axis_tready = !buf_valid || (m_axis_tready && lane_is_final);
    assign m_axis_tvalid = buf_valid;
    assign m_axis_tdata  = (lane == 2'd0) ? buf_data[7:0]   :
                           (lane == 2'd1) ? buf_data[15:8]  :
                           (lane == 2'd2) ? buf_data[23:16] :
                                            buf_data[31:24];
    assign m_axis_tlast  = buf_valid && buf_last && lane_is_final;

    always @(posedge aclk) begin
        if (!aresetn) begin
            buf_valid <= 1'b0;
            buf_data  <= 32'd0;
            buf_keep  <= 4'd0;
            buf_last  <= 1'b0;
            lane      <= 2'd0;
        end else begin
            if (!buf_valid) begin
                if (s_axis_tvalid && (s_axis_tkeep != 4'b0000)) begin
                    buf_valid <= 1'b1;
                    buf_data  <= s_axis_tdata;
                    buf_keep  <= s_axis_tkeep;
                    buf_last  <= s_axis_tlast;
                    lane      <= s_axis_tkeep[0] ? 2'd0 :
                                 s_axis_tkeep[1] ? 2'd1 :
                                 s_axis_tkeep[2] ? 2'd2 : 2'd3;
                end
            end else if (m_axis_tready) begin
                if (lane_is_final) begin
                    if (s_axis_tvalid && (s_axis_tkeep != 4'b0000)) begin
                        buf_valid <= 1'b1;
                        buf_data  <= s_axis_tdata;
                        buf_keep  <= s_axis_tkeep;
                        buf_last  <= s_axis_tlast;
                        lane      <= s_axis_tkeep[0] ? 2'd0 :
                                     s_axis_tkeep[1] ? 2'd1 :
                                     s_axis_tkeep[2] ? 2'd2 : 2'd3;
                    end else begin
                        buf_valid <= 1'b0;
                        lane      <= 2'd0;
                    end
                end else begin
                    if (lane == 2'd0)
                        lane <= buf_keep[1] ? 2'd1 : (buf_keep[2] ? 2'd2 : 2'd3);
                    else if (lane == 2'd1)
                        lane <= buf_keep[2] ? 2'd2 : 2'd3;
                    else
                        lane <= 2'd3;
                end
            end
        end
    end
endmodule

module axis_dma_8to32 (
    input  wire        aclk,
    input  wire        aresetn,

    // 8-bit AXI4-Stream Slave (from PQC core)
    input  wire        s_axis_tvalid,
    input  wire [7:0]  s_axis_tdata,
    input  wire        s_axis_tlast,
    output wire        s_axis_tready,

    // 32-bit AXI4-Stream Master (to DMA S2MM)
    output reg         m_axis_tvalid,
    output reg  [31:0] m_axis_tdata,
    output reg  [3:0]  m_axis_tkeep,
    output reg         m_axis_tlast,
    input  wire        m_axis_tready
);
    reg [31:0] acc_data;
    reg [3:0]  acc_keep;
    reg [1:0]  cnt;

    wire out_can_accept = !m_axis_tvalid || m_axis_tready;
    wire will_flush     = (cnt == 2'd3) || s_axis_tlast;

    assign s_axis_tready = !will_flush || out_can_accept;

    always @(posedge aclk) begin
        if (!aresetn) begin
            acc_data      <= 32'd0;
            acc_keep      <= 4'd0;
            cnt           <= 2'd0;
            m_axis_tvalid <= 1'b0;
            m_axis_tdata  <= 32'd0;
            m_axis_tkeep  <= 4'd0;
            m_axis_tlast  <= 1'b0;
        end else begin
            if (m_axis_tvalid && m_axis_tready)
                m_axis_tvalid <= 1'b0;

            if (s_axis_tvalid && s_axis_tready) begin
                if (will_flush) begin
                    m_axis_tvalid <= 1'b1;
                    m_axis_tlast  <= s_axis_tlast;
                    case (cnt)
                        2'd0: begin
                            m_axis_tdata <= {24'd0, s_axis_tdata};
                            m_axis_tkeep <= 4'b0001;
                        end
                        2'd1: begin
                            m_axis_tdata <= {16'd0, s_axis_tdata, acc_data[7:0]};
                            m_axis_tkeep <= 4'b0011;
                        end
                        2'd2: begin
                            m_axis_tdata <= {8'd0, s_axis_tdata, acc_data[15:0]};
                            m_axis_tkeep <= 4'b0111;
                        end
                        default: begin
                            m_axis_tdata <= {s_axis_tdata, acc_data[23:0]};
                            m_axis_tkeep <= 4'b1111;
                        end
                    endcase
                    acc_data <= 32'd0;
                    acc_keep <= 4'd0;
                    cnt      <= 2'd0;
                end else begin
                    case (cnt)
                        2'd0: begin
                            acc_data[7:0] <= s_axis_tdata;
                            acc_keep      <= 4'b0001;
                        end
                        2'd1: begin
                            acc_data[15:8] <= s_axis_tdata;
                            acc_keep       <= 4'b0011;
                        end
                        default: begin
                            acc_data[23:16] <= s_axis_tdata;
                            acc_keep        <= 4'b0111;
                        end
                    endcase
                    cnt <= cnt + 2'd1;
                end
            end
        end
    end
endmodule
`default_nettype wire
