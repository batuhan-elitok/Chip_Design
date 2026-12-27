`timescale 1ns/1ps
`default_nettype none
// Internal secret-key stream loader for ML-KEM-1024 (mlkem_secure_wrapper sec_out_*).
// Receives exactly 32 bytes (256-bit shared secret ss) MSB-first without exposing the key
// to any external bus. Enforces exact 32-byte frame length and supports zeroize/abort wipe.
module key_stream_loader (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         zeroize,
    input  wire         abort_wipe,
    input  wire         accept_en,
    input  wire         sec_key_valid,
    input  wire [7:0]   sec_key_data,
    input  wire         sec_key_last,
    output wire         sec_key_ready,
    output reg  [255:0] key_out,
    output reg          key_loaded,
    output reg          key_err
);
    reg [5:0] byte_cnt; // 0..31 normal, 32 = overflow drain

    assign sec_key_ready = accept_en && !zeroize && !abort_wipe;

    always @(posedge clk) begin
        if (!rst_n || zeroize || abort_wipe) begin
            key_out    <= 256'd0;
            key_loaded <= 1'b0;
            key_err    <= 1'b0;
            byte_cnt   <= 6'd0;
        end else if (sec_key_valid && sec_key_ready) begin
            if (byte_cnt == 6'd32) begin
                // Drain oversized frame while keeping key wiped
                key_out    <= 256'd0;
                key_loaded <= 1'b0;
                key_err    <= 1'b1;
                if (sec_key_last) begin
                    byte_cnt <= 6'd0;
                end
            end else if (byte_cnt == 6'd31) begin
                if (sec_key_last) begin
                    key_out    <= {key_out[247:0], sec_key_data};
                    key_loaded <= 1'b1;
                    key_err    <= 1'b0;
                    byte_cnt   <= 6'd0;
                end else begin
                    // More than 32 bytes: reject and wipe
                    key_out    <= 256'd0;
                    key_loaded <= 1'b0;
                    key_err    <= 1'b1;
                    byte_cnt   <= 6'd32;
                end
            end else begin
                if (sec_key_last) begin
                    // Fewer than 32 bytes: reject and wipe
                    key_out    <= 256'd0;
                    key_loaded <= 1'b0;
                    key_err    <= 1'b1;
                    byte_cnt   <= 6'd0;
                end else begin
                    key_out    <= {key_out[247:0], sec_key_data};
                    key_loaded <= 1'b0;
                    key_err    <= 1'b0;
                    byte_cnt   <= byte_cnt + 6'd1;
                end
            end
        end
    end
endmodule
`default_nettype wire
