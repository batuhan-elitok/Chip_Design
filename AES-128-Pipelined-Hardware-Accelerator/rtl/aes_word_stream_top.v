`timescale 1ns / 1ps
// Narrow board-integration adapter. Four MSB-first 32-bit beats form one
// 128-bit key or plaintext block. in_is_key must remain constant per frame.
// Output ciphertext is serialized MSB-first. No pin assignments are implied.
module aes_word_stream_top (
    input wire aclk,
    input wire aresetn,
    input wire [31:0] in_data,
    input wire in_valid,
    input wire in_is_key,
    output wire in_ready,
    output wire [31:0] out_data,
    output wire out_valid,
    input wire out_ready,
    output wire idle
);
    reg [127:0] key_reg, in_shift, pending_block, out_shift;
    reg [1:0] in_index, out_index;
    reg frame_is_key, pending_valid, out_active;
    wire core_in_ready, core_out_valid, core_idle;
    wire [127:0] core_out_data;
    wire core_out_ready = aresetn && !out_active;
    wire [127:0] assembled = {in_shift[95:0], in_data};

    // A key update cannot overtake a previously assembled plaintext block.
    assign in_ready = aresetn && !pending_valid &&
                      ((in_index == 0) || (in_is_key == frame_is_key));
    assign out_data = out_shift[127:96];
    assign out_valid = aresetn && out_active;
    assign idle = aresetn && core_idle && !pending_valid && !out_active && (in_index == 0);

    aes_axi_stream_wrapper core (
        .aclk(aclk), .aresetn(aresetn), .key(key_reg),
        .s_axis_tdata(pending_block), .s_axis_tvalid(pending_valid), .s_axis_tready(core_in_ready),
        .m_axis_tdata(core_out_data), .m_axis_tvalid(core_out_valid), .m_axis_tready(core_out_ready),
        .idle(core_idle)
    );

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            key_reg <= 0; in_shift <= 0; pending_block <= 0; out_shift <= 0;
            in_index <= 0; out_index <= 0; frame_is_key <= 0;
            pending_valid <= 0; out_active <= 0;
        end else begin
            if (pending_valid && core_in_ready) pending_valid <= 0;
            if (in_valid && in_ready) begin
                if (in_index == 0) frame_is_key <= in_is_key;
                in_shift <= assembled;
                in_index <= in_index + 1'b1;
                if (in_index == 3) begin
                    if (frame_is_key) key_reg <= assembled;
                    else begin
                        pending_block <= assembled;
                        pending_valid <= 1;
                    end
                end
            end
            if (core_out_valid && core_out_ready) begin
                out_shift <= core_out_data;
                out_index <= 0;
                out_active <= 1;
            end else if (out_valid && out_ready) begin
                out_shift <= {out_shift[95:0], 32'b0};
                out_index <= out_index + 1'b1;
                if (out_index == 3) out_active <= 0;
            end
        end
    end
endmodule
