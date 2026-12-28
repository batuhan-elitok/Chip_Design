`timescale 1ns/1ps
`default_nettype none
// Block-streaming 256-coefficient NTT/INTT backed by synchronous True Dual-Port BRAM
// and a 4-stage pipelined Barrett modular multiplier (100+ MHz Artix-7 timing target).
// Load -> start -> compute -> drain. Optional sequential RAM scrub after reset release.
module ntt_core #(parameter integer IMPL=1, parameter integer RESET_SCRUB=0)(
    input  wire        clk,rst_n,
    input  wire        load_valid, output wire load_ready, input wire [11:0] load_data,
    input  wire        start, input wire inverse, output wire start_ready,
    output wire        busy, output reg done, output reg error,
    output wire        out_valid, input wire out_ready,
    output wire [11:0] out_data, output wire [7:0] out_index
);
    localparam [3:0] LOAD=0, RD=1, EX=2, WR=3, SCALE_RD=4, SCALE_EX=5,
                     SCALE_WR=6, OUT_RD=7, OUT_WAIT=8, SCRUB=9;
    reg [3:0]  state;
    reg [2:0]  ex_step;
    reg [8:0]  loaded, span, base, j;
    reg [6:0]  k;
    reg [7:0]  idx;
    reg        inv, bad;
    reg [11:0] wr0, wr1;
    wire [11:0] z, t, y0, y1;
    wire       scale=(state==SCALE_EX);
    wire [7:0] addr0=j[7:0];
    wire [7:0] addr1=j[7:0]+span[7:0];

    // Synchronous True Dual-Port BRAM (256 x 12-bit -> 1x RAMB18E1).
    reg        ram_en_a, ram_we_a, ram_en_b, ram_we_b;
    reg  [7:0] ram_addr_a, ram_addr_b;
    reg [11:0] ram_din_a, ram_din_b;
    wire [11:0] u, v;
    dp_bram_sync #(.DEPTH(256), .ADDR_W(8), .DATA_W(12)) ram(
        .clk(clk),
        .en_a(ram_en_a), .we_a(ram_we_a), .addr_a(ram_addr_a), .din_a(ram_din_a), .dout_a(u),
        .en_b(ram_en_b), .we_b(ram_we_b), .addr_b(ram_addr_b), .din_b(ram_din_b), .dout_b(v)
    );

    function [11:0] madd;
        input [11:0] a_in, b_in;
        reg [12:0] s;
        begin s={1'b0,a_in}+{1'b0,b_in}; madd=(s>=13'd3329) ? s-13'd3329 : s; end
    endfunction
    function [11:0] msub;
        input [11:0] a_in, b_in;
        begin msub=(a_in>=b_in) ? ({1'b0,a_in}-{1'b0,b_in}) : ({1'b0,a_in}+13'd3329-{1'b0,b_in}); end
    endfunction

    twiddle_rom rom(1'b0, k, z);

    wire [11:0] mul_a = (scale) ? v : (inv ? msub(v, u) : v);
    wire [11:0] mul_b = (scale) ? 12'd3303 : z;
    wire        mul_feed = (state==EX || state==SCALE_EX) && (ex_step==3'd0);

    residue_mul_pipe #(.IMPL(IMPL)) mult(
        .clk(clk), .rst_n(rst_n),
        .a(mul_feed ? mul_a : 12'd0),
        .b(mul_feed ? mul_b : 12'd0),
        .r(t)
    );

    assign y0 = scale ? t : (inv ? madd(u, v) : madd(u, t));
    assign y1 = inv ? t : msub(u, t);

    assign load_ready  = (state==LOAD && loaded<9'd256);
    assign start_ready = (state==LOAD && loaded==9'd256);
    assign busy        = (state!=LOAD);
    assign out_valid   = (state==OUT_WAIT);
    assign out_data    = out_valid ? u : 12'd0;
    assign out_index   = out_valid ? idx : 8'd0;

    always @* begin
        ram_en_a=0; ram_we_a=0; ram_addr_a=8'd0; ram_din_a=12'd0;
        ram_en_b=0; ram_we_b=0; ram_addr_b=8'd0; ram_din_b=12'd0;
        if (rst_n) begin
            case (state)
                SCRUB: begin
                    ram_en_a=1; ram_we_a=1; ram_addr_a=idx; ram_din_a=12'd0;
                    ram_en_b=1; ram_we_b=0; ram_addr_b=8'd0; // clears dout_b to 0 once addr 0 is wiped
                end
                LOAD: if (load_ready && load_valid) begin
                    ram_en_a=1; ram_we_a=1; ram_addr_a=loaded[7:0];
                    ram_din_a=(load_data<12'd3329) ? load_data : 12'd0;
                end
                RD: begin
                    ram_en_a=1; ram_addr_a=addr0;
                    ram_en_b=1; ram_addr_b=addr1;
                end
                WR: begin
                    ram_en_a=1; ram_we_a=1; ram_addr_a=addr0; ram_din_a=wr0;
                    ram_en_b=1; ram_we_b=1; ram_addr_b=addr1; ram_din_b=wr1;
                end
                SCALE_RD: begin
                    ram_en_b=1; ram_addr_b=idx;
                end
                SCALE_WR: begin
                    ram_en_a=1; ram_we_a=1; ram_addr_a=idx; ram_din_a=wr0;
                end
                OUT_RD: begin
                    ram_en_a=1; ram_addr_a=idx;
                end
                default: ;
            endcase
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state<=RESET_SCRUB ? SCRUB : LOAD; ex_step<=0; loaded<=0; span<=0; base<=0; j<=0; k<=0; idx<=0;
            inv<=0; bad<=0; done<=0; error<=0; wr0<=0; wr1<=0;
        end else begin
            done<=0; error<=0;
            case (state)
                SCRUB: begin
                    if (idx==8'd255) begin idx<=0; state<=LOAD; end
                    else idx<=idx+1'b1;
                end
                LOAD: begin
                    if (load_ready && load_valid) begin
                        loaded<=loaded+1'b1;
                        if (load_data>=12'd3329) bad<=1;
                    end
                    if (start_ready && start) begin
                        if (bad) begin loaded<=0; bad<=0; done<=1; error<=1; end
                        else begin
                            inv<=inverse; span<=inverse ? 9'd2 : 9'd128;
                            k<=inverse ? 7'd127 : 7'd1; j<=0; base<=0; idx<=0; ex_step<=0; state<=RD;
                        end
                    end
                end
                RD: begin ex_step<=0; state<=EX; end
                EX: begin
                    if (ex_step==3'd4) begin
                        wr0<=y0; wr1<=y1; ex_step<=0; state<=WR;
                    end else begin
                        ex_step<=ex_step+1'b1;
                    end
                end
                WR: begin
                    if (j+9'd1<base+span) begin j<=j+1'b1; state<=RD; end
                    else begin
                        k<=inv ? k-1'b1 : k+1'b1;
                        if (base+(span<<1)<9'd256) begin
                            base<=base+(span<<1); j<=base+(span<<1); state<=RD;
                        end else if ((!inv && span==9'd2) || (inv && span==9'd128)) begin
                            idx<=0; state<=inv ? SCALE_RD : OUT_RD;
                        end else begin span<=inv ? (span<<1) : (span>>1); base<=0; j<=0; state<=RD; end
                    end
                end
                SCALE_RD: begin ex_step<=0; state<=SCALE_EX; end
                SCALE_EX: begin
                    if (ex_step==3'd4) begin
                        wr0<=y0; ex_step<=0; state<=SCALE_WR;
                    end else begin
                        ex_step<=ex_step+1'b1;
                    end
                end
                SCALE_WR: begin
                    if (idx==8'd255) begin idx<=0; state<=OUT_RD; end
                    else begin idx<=idx+1'b1; state<=SCALE_RD; end
                end
                OUT_RD: state<=OUT_WAIT;
                OUT_WAIT: if (out_ready) begin
                    if (idx==8'd255) begin loaded<=0; bad<=0; done<=1; state<=LOAD; end
                    else begin idx<=idx+1'b1; state<=OUT_RD; end
                end
                default: begin state<=LOAD; loaded<=0; bad<=0; error<=1; end
            endcase
        end
    end
endmodule
`default_nettype wire
