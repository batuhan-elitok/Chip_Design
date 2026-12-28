`timescale 1ns/1ps
`default_nettype none
// Zero-DSP, pipelined ML-DSA-87 auxiliary arithmetic engine:
//   - AUX_POWER2ROUND (3'd0): dst_a = r1 [0..1023], dst_b = r0 mod q
//   - AUX_DECOMPOSE_W1 (3'd1): dst_a = HighBits(src_a) [0..15]
//   - AUX_DECOMPOSE_R0_NORM (3'd2): check |LowBits(src_a)| >= bound -> norm_fail
//   - AUX_NORM_CHECK (3'd3): check |center_q(src_a)| >= bound -> norm_fail
//   - AUX_MAKE_HINT (3'd4): dst_a = MakeHint(z=src_a, r=src_b), accumulates hint_count
//   - AUX_USE_HINT (3'd5): dst_a = UseHint(h=src_a[0], r=src_b) [0..15]
//
// Uses proven division-free zero-DSP Decompose (2*gamma2 = 2^19 - 2^9) verified over all 8,380,417 residues.
module mldsa_aux (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [2:0]  mode,
    input  wire [5:0]  src_a_slot,
    input  wire [5:0]  src_b_slot,
    input  wire [5:0]  dst_a_slot,
    input  wire [5:0]  dst_b_slot,
    input  wire [22:0] norm_bound,
    input  wire        clear_flags, // Clear norm_fail and hint_count when asserted with start
    output wire        busy,
    output reg         done,
    output reg         norm_fail,
    output reg  [10:0] hint_count,

    // Synchronous TDP poly_mem interface
    output reg         pa_en,
    output reg         pa_we,
    output reg  [13:0] pa_addr,
    output reg  [23:0] pa_din,
    input  wire [23:0] pa_dout,

    output reg         pb_en,
    output reg         pb_we,
    output reg  [13:0] pb_addr,
    output reg  [23:0] pb_din,
    input  wire [23:0] pb_dout
);
    localparam [22:0] Q      = 23'd8380417;
    localparam [22:0] Q_HALF = 23'd4190208; // (Q - 1) / 2

    localparam [2:0] AUX_POWER2ROUND       = 3'd0;
    localparam [2:0] AUX_DECOMPOSE_W1      = 3'd1;
    localparam [2:0] AUX_DECOMPOSE_R0_NORM = 3'd2;
    localparam [2:0] AUX_NORM_CHECK        = 3'd3;
    localparam [2:0] AUX_MAKE_HINT         = 3'd4;
    localparam [2:0] AUX_USE_HINT          = 3'd5;

    localparam [1:0] ST_IDLE = 2'd0, ST_RUN = 2'd1;

    reg [1:0]  state;
    reg [2:0]  mode_r;
    reg [5:0]  sa_r, sb_r, da_r, db_r;
    reg [22:0] bound_r;
    reg        phase;      // 0: read, 1: write
    reg [8:0]  idx;
    reg        issuing;
    reg [3:0]  drain_cnt;

    // Stage 0: BRAM read issued
    reg        rd_v;
    reg [7:0]  rd_idx;

    wire [22:0] a_in = pa_dout[22:0];
    wire [22:0] b_in = pb_dout[22:0];
    wire [22:0] rz_sum;
    mldsa_mod_add u_rz_add (.a(b_in), .b(a_in), .res(rz_sum));

    // Select primary operand r for Decompose/Power2Round/NormCheck:
    //   POWER2ROUND, DECOMPOSE_W1, DECOMPOSE_R0_NORM, NORM_CHECK -> a_in
    //   MAKE_HINT, USE_HINT -> b_in (and MAKE_HINT uses rz_sum in second HighBits lane)
    wire [22:0] prim_r = (mode_r == AUX_MAKE_HINT || mode_r == AUX_USE_HINT) ? b_in : a_in;

    // Stage 1 (registered): a1_p1 = (r + 127) >> 7 for primary and secondary lanes
    reg        s1_v;
    reg [7:0]  s1_idx;
    reg [22:0] s1_r;
    reg        s1_hbit;
    reg [16:0] s1_a1p;
    reg [16:0] s1_a1s; // secondary lane for MakeHint(z, r): HighBits((r+z) mod q)

    wire [23:0] prim_r_plus127 = {1'b0, prim_r} + 24'd127;
    wire [23:0] sec_r_plus127  = {1'b0, rz_sum} + 24'd127;

    // Stage 2 (registered): compute r1 = (((a1 << 10) + a1 + 2^21) >> 22) & 15
    reg        s2_v;
    reg [7:0]  s2_idx;
    reg [22:0] s2_r;
    reg        s2_hbit;
    reg [3:0]  s2_r1p;
    reg [3:0]  s2_r1s;

    wire [26:0] mul_p = {s1_a1p, 10'd0} + {10'd0, s1_a1p} + 27'd2097152;
    wire [26:0] mul_s = {s1_a1s, 10'd0} + {10'd0, s1_a1s} + 27'd2097152;

    // Stage 3 (registered): intermediate Decompose r0, Power2Round, centered norm, MakeHint
    // Stage 4 (registered -> wb): finalize |r0| >= bound norm check & UseHint without adding latency.
    // Parity check:
    //   Cycle 0 (phase=0): BRAM read issued -> posedge 1: rd_v=1, pa_dout/pb_dout valid
    //   Cycle 1 (phase=1): s1 captured at posedge 2
    //   Cycle 2 (phase=0): s2 captured at posedge 3
    //   Cycle 3 (phase=1): s3 captured at posedge 4 (splits 18-level s2->s3 path in half)
    //   Cycle 4 (phase=0): wb captured at posedge 5 (phase==1 during Cycle 5 -> zero BRAM conflicts)
    reg        s3_v;
    reg [7:0]  s3_idx;
    reg [22:0] s3_da, s3_db;
    reg signed [24:0] s3_r0;
    reg [22:0] s3_center_abs;
    reg [3:0]  s3_r1p;
    reg        s3_hbit;
    reg        s3_hinc;

    reg        wb_v;
    reg [7:0]  wb_idx;
    reg [22:0] wb_da, wb_db;
    reg        wb_nfail;
    reg        wb_hinc;

    // Combinational Stage 2 -> Stage 3 logic (balanced depth for >100 MHz Artix-7 closure)
    // 1. Decompose r0 (signed centered in [-gamma2, gamma2])
    wire signed [24:0] s2_r0_raw = $signed({2'd0, s2_r})
                                 - $signed({2'd0, s2_r1p, 19'd0})
                                 + $signed({12'd0, s2_r1p, 9'd0});
    wire signed [24:0] s2_r0     = (s2_r0_raw > $signed({2'd0, Q_HALF})) ? (s2_r0_raw - $signed({2'd0, Q})) : s2_r0_raw;

    // 2. Power2Round (d = 13)
    wire [23:0]        p2r_t     = {1'b0, s2_r} + 24'd4095;
    wire [9:0]         p2r_r1    = p2r_t[22:13];
    wire signed [24:0] p2r_r0    = $signed({2'd0, s2_r}) - $signed({2'd0, p2r_r1, 13'd0});
    wire [22:0]        p2r_r0_q  = p2r_r0[24] ? (p2r_r0[22:0] + Q) : p2r_r0[22:0];

    // 3. Centered infinity norm |center_q(s2_r)|
    wire [22:0]        center_abs = (s2_r > Q_HALF) ? (Q - s2_r) : s2_r;

    // 4. MakeHint
    wire               mh_bit     = (s2_r1p != s2_r1s);

    // Combinational Stage 3 -> Stage 4 (wb) logic
    wire [22:0]        s3_r0_abs  = s3_r0[24] ? (23'd0 - s3_r0[22:0]) : s3_r0[22:0];
    wire [3:0]         uh_val     = (!s3_hbit) ? s3_r1p :
                                    (!s3_r0[24] && s3_r0 != 25'sd0) ? (s3_r1p + 4'd1) :
                                                                      (s3_r1p - 4'd1);

    assign busy = (state != ST_IDLE);

    // BRAM port mux
    always @(*) begin
        pa_en   = 1'b0;
        pa_we   = 1'b0;
        pa_addr = 14'd0;
        pa_din  = 24'd0;
        pb_en   = 1'b0;
        pb_we   = 1'b0;
        pb_addr = 14'd0;
        pb_din  = 24'd0;

        if (state == ST_RUN) begin
            if (phase == 1'b0) begin
                if (issuing) begin
                    pa_en   = 1'b1;
                    pa_addr = {sa_r, idx[7:0]};
                    if (mode_r == AUX_MAKE_HINT || mode_r == AUX_USE_HINT) begin
                        pb_en   = 1'b1;
                        pb_addr = {sb_r, idx[7:0]};
                    end
                end
            end else begin
                if (wb_v) begin
                    case (mode_r)
                        AUX_POWER2ROUND: begin
                            pa_en   = 1'b1;
                            pa_we   = 1'b1;
                            pa_addr = {da_r, wb_idx};
                            pa_din  = {1'b0, wb_da};
                            pb_en   = 1'b1;
                            pb_we   = 1'b1;
                            pb_addr = {db_r, wb_idx};
                            pb_din  = {1'b0, wb_db};
                        end
                        AUX_DECOMPOSE_W1, AUX_MAKE_HINT, AUX_USE_HINT: begin
                            pa_en   = 1'b1;
                            pa_we   = 1'b1;
                            pa_addr = {da_r, wb_idx};
                            pa_din  = {1'b0, wb_da};
                        end
                        default: ; // NORM checks only update norm_fail flag
                    endcase
                end
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state      <= ST_IDLE;
            mode_r     <= 3'd0;
            sa_r       <= 6'd0;
            sb_r       <= 6'd0;
            da_r       <= 6'd0;
            db_r       <= 6'd0;
            bound_r    <= 23'd0;
            phase      <= 1'b0;
            idx        <= 9'd0;
            issuing    <= 1'b0;
            drain_cnt  <= 4'd0;
            done       <= 1'b0;
            norm_fail  <= 1'b0;
            hint_count <= 11'd0;
            rd_v       <= 1'b0;
            rd_idx     <= 8'd0;
            s1_v       <= 1'b0;
            s1_idx     <= 8'd0;
            s1_r       <= 23'd0;
            s1_hbit    <= 1'b0;
            s1_a1p     <= 17'd0;
            s1_a1s     <= 17'd0;
            s2_v       <= 1'b0;
            s2_idx     <= 8'd0;
            s2_r       <= 23'd0;
            s2_hbit    <= 1'b0;
            s2_r1p     <= 4'd0;
            s2_r1s     <= 4'd0;
            s3_v          <= 1'b0;
            s3_idx        <= 8'd0;
            s3_da         <= 23'd0;
            s3_db         <= 23'd0;
            s3_r0         <= 25'sd0;
            s3_center_abs <= 23'd0;
            s3_r1p        <= 4'd0;
            s3_hbit       <= 1'b0;
            s3_hinc       <= 1'b0;
            wb_v          <= 1'b0;
            wb_idx        <= 8'd0;
            wb_da         <= 23'd0;
            wb_db         <= 23'd0;
            wb_nfail      <= 1'b0;
            wb_hinc       <= 1'b0;
        end else begin
            done   <= 1'b0;
            rd_v   <= 1'b0;
            s1_v   <= rd_v;
            s2_v   <= s1_v;
            s3_v   <= s2_v;
            wb_v   <= s3_v;

            // Pipeline Stage 1
            if (rd_v) begin
                s1_idx  <= rd_idx;
                s1_r    <= prim_r;
                s1_hbit <= a_in[0];
                s1_a1p  <= prim_r_plus127[23:7];
                s1_a1s  <= sec_r_plus127[23:7];
            end

            // Pipeline Stage 2
            if (s1_v) begin
                s2_idx  <= s1_idx;
                s2_r    <= s1_r;
                s2_hbit <= s1_hbit;
                s2_r1p  <= mul_p[25:22];
                s2_r1s  <= mul_s[25:22];
            end

            // Pipeline Stage 3
            s3_hinc <= 1'b0;
            if (s2_v) begin
                s3_idx        <= s2_idx;
                s3_r0         <= s2_r0;
                s3_center_abs <= center_abs;
                s3_r1p        <= s2_r1p;
                s3_hbit       <= s2_hbit;
                case (mode_r)
                    AUX_POWER2ROUND: begin
                        s3_da <= {13'd0, p2r_r1};
                        s3_db <= p2r_r0_q;
                    end
                    AUX_DECOMPOSE_W1: begin
                        s3_da <= {19'd0, s2_r1p};
                        s3_db <= 23'd0;
                    end
                    AUX_MAKE_HINT: begin
                        s3_da   <= {22'd0, mh_bit};
                        s3_db   <= 23'd0;
                        s3_hinc <= mh_bit;
                    end
                    default: begin
                        s3_da <= 23'd0;
                        s3_db <= 23'd0;
                    end
                endcase
            end

            // Stage 4 -> Writeback reg (completes |r0| >= bound & UseHint cleanly)
            wb_nfail <= 1'b0;
            wb_hinc  <= 1'b0;
            if (s3_v) begin
                wb_idx  <= s3_idx;
                wb_da   <= (mode_r == AUX_USE_HINT) ? {19'd0, uh_val} : s3_da;
                wb_db   <= s3_db;
                wb_hinc <= s3_hinc;
                if (mode_r == AUX_DECOMPOSE_R0_NORM)
                    wb_nfail <= (s3_r0_abs >= bound_r);
                else if (mode_r == AUX_NORM_CHECK)
                    wb_nfail <= (s3_center_abs >= bound_r);
            end

            // Sticky flag update aligned with wb_v (2 cycles before done)
            if (wb_v) begin
                if (wb_nfail)
                    norm_fail <= 1'b1;
                if (wb_hinc)
                    hint_count <= hint_count + 11'd1;
            end

            // Control FSM
            case (state)
                ST_IDLE: if (start) begin
                    mode_r  <= mode;
                    sa_r    <= src_a_slot;
                    sb_r    <= src_b_slot;
                    da_r    <= dst_a_slot;
                    db_r    <= dst_b_slot;
                    bound_r <= norm_bound;
                    if (clear_flags) begin
                        norm_fail  <= 1'b0;
                        hint_count <= 11'd0;
                    end
                    phase   <= 1'b0;
                    idx     <= 9'd0;
                    issuing <= 1'b1;
                    state   <= ST_RUN;
                end

                ST_RUN: begin
                    phase <= ~phase;
                    if (phase == 1'b0 && issuing) begin
                        rd_v   <= 1'b1;
                        rd_idx <= idx[7:0];
                        if (idx == 9'd255) begin
                            issuing   <= 1'b0;
                            drain_cnt <= 4'd6;
                        end else begin
                            idx <= idx + 9'd1;
                        end
                    end else if (!issuing) begin
                        if (drain_cnt == 4'd0) begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end else begin
                            drain_cnt <= drain_cnt - 4'd1;
                        end
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
