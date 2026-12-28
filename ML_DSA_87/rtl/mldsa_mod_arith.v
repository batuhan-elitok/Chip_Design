`timescale 1ns/1ps
`default_nettype none
// 23-bit modular arithmetic for ML-DSA-87 (NIST FIPS 204): q = 8,380,417 = 2^23 - 2^13 + 1.
// Contains:
//   - mldsa_mod_add:         combinational canonical (a + b) mod q
//   - mldsa_mod_sub:         combinational canonical (a - b) mod q
//   - mldsa_solinas_mul_pipe: 4-stage pipelined canonical (a * b) mod q using 2 DSP48E1 slices
//                             and zero-DSP shift-add Solinas reduction (2^23 == 2^13 - 1 mod q).

/* verilator lint_off DECLFILENAME */
module mldsa_mod_add (
    input  wire [22:0] a,
    input  wire [22:0] b,
    output wire [22:0] res
);
    localparam [23:0] Q = 24'd8380417;
    wire [23:0] sum  = {1'b0, a} + {1'b0, b};
    wire [23:0] diff = sum - Q;
    assign res = (sum >= Q) ? diff[22:0] : sum[22:0];
endmodule

module mldsa_mod_sub (
    input  wire [22:0] a,
    input  wire [22:0] b,
    output wire [22:0] res
);
    localparam [23:0] Q = 24'd8380417;
    wire [23:0] a_ext = {1'b0, a};
    wire [23:0] b_ext = {1'b0, b};
    wire [23:0] d_pos = a_ext - b_ext;
    wire [23:0] d_adj = a_ext + Q - b_ext;
    assign res = (a >= b) ? d_pos[22:0] : d_adj[22:0];
endmodule

module mldsa_solinas_mul_pipe (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        in_valid,
    input  wire [22:0] a,
    input  wire [22:0] b,
    output reg         out_valid,
    output reg  [22:0] res
);
    localparam signed [25:0] Q_S26 = 26'sd8380417;

    // Stage 1: Split 23x23 product into 23x17 + 23x6 (2 DSP48E1 slices with internal registers)
    reg         v1;
    (* use_dsp = "yes" *) reg [39:0] p_lo_r;
    (* use_dsp = "yes" *) reg [28:0] p_hi_r;

    // Stage 2: Combine partial products into 46-bit registered product
    reg         v2;
    reg  [45:0] p_r;

    // Stage 3: Solinas Fold 1 (2^23 == 2^13 - 1 mod q) -> signed 26-bit s_r in [-7.14M, +24.09M]
    reg                v3;
    reg  signed [25:0] s_r;

    wire [22:0] p0 = p_r[22:0];
    wire [9:0]  p1 = p_r[32:23];
    wire [9:0]  p2 = p_r[42:33];
    wire [2:0]  p3 = p_r[45:43];

    wire [11:0] p123 = {2'd0, p1} + {2'd0, p2} + {9'd0, p3};
    wire [10:0] p23  = {1'd0, p2} + {8'd0, p3};

    wire signed [25:0] term_p0   = $signed({3'd0, p0});
    wire signed [25:0] term_s13  = $signed({1'd0, p123, 13'd0});
    wire signed [25:0] term_s10  = $signed({5'd0, p23,  10'd0});
    wire signed [25:0] term_s20  = $signed({3'd0, p3,   20'd0});
    wire signed [25:0] term_p123 = $signed({14'd0, p123});
    wire signed [25:0] s_comb    = term_p0 + term_s13 - term_s10 - term_s20 - term_p123;

    // Stage 4: Signed top-bit fold (h = s_r[25:23] in [-1, 2]) + canonical [0, q-1] selection
    wire signed [2:0]  h_s3    = s_r[25:23];
    wire [22:0]        lo_u23  = s_r[22:0];
    wire signed [25:0] h_ext   = {{23{h_s3[2]}}, h_s3};
    wire signed [25:0] h_sh13  = {{10{h_s3[2]}}, h_s3, 13'd0};
    wire signed [25:0] t_s26   = $signed({3'd0, lo_u23}) + h_sh13 - h_ext;
    wire signed [25:0] t_plus  = t_s26 + Q_S26;
    wire signed [25:0] t_minus = t_s26 - Q_S26;
    wire [22:0]        res_c   = t_s26[25]          ? t_plus[22:0]  :
                                 (t_s26 >= Q_S26)   ? t_minus[22:0] :
                                                      t_s26[22:0];

    always @(posedge clk) begin
        if (!rst_n) begin
            v1        <= 1'b0;
            p_lo_r    <= 40'd0;
            p_hi_r    <= 29'd0;
            v2        <= 1'b0;
            p_r       <= 46'd0;
            v3        <= 1'b0;
            s_r       <= 26'sd0;
            out_valid <= 1'b0;
            res       <= 23'd0;
        end else begin
            // Stage 1
            v1     <= in_valid;
            p_lo_r <= a * b[16:0];
            p_hi_r <= a * b[22:17];

            // Stage 2
            v2  <= v1;
            p_r <= {6'd0, p_lo_r} + {p_hi_r, 17'd0};

            // Stage 3
            v3  <= v2;
            s_r <= s_comb;

            // Stage 4
            out_valid <= v3;
            res       <= res_c;
        end
    end
endmodule
`default_nettype wire
