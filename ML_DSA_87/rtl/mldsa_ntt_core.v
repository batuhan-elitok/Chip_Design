`timescale 1ns/1ps
`default_nettype none
// Unified pipelined 256-point ML-DSA-87 NTT / INTT / Pointwise / Add / Sub / ShiftD / Neg engine.
// Operates directly on synchronous True Dual-Port BRAM (poly_mem: 16384 x 24-bit, 1-cycle read).
// Shares a single 2-DSP 4-stage mldsa_solinas_mul_pipe across all arithmetic modes.
//
// Modes:
//   3'd0 MODE_NTT:     poly[dst] = NTT(poly[dst])
//   3'd1 MODE_INTT:    poly[dst] = INTT(poly[dst])  (includes N^-1 = 8347681 scaling)
//   3'd2 MODE_PW_MUL:  poly[dst] = poly[src_a] * poly[src_b] mod q
//   3'd3 MODE_PW_MAC:  poly[dst] = poly[dst] + poly[src_a] * poly[src_b] mod q
//   3'd4 MODE_ADD:     poly[dst] = poly[src_a] + poly[src_b] mod q
//   3'd5 MODE_SUB:     poly[dst] = poly[src_a] - poly[src_b] mod q
//   3'd6 MODE_SHIFT_D: poly[dst] = (poly[src_a] << 13) mod q  (for t1 in [0..1023])
//   3'd7 MODE_NEG:     poly[dst] = (Q - poly[src_a]) mod q
module mldsa_ntt_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [2:0]  mode,
    input  wire [5:0]  dst_slot,
    input  wire [5:0]  src_a_slot,
    input  wire [5:0]  src_b_slot,
    output wire        busy,
    output reg         done,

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
    localparam [22:0] Q     = 23'd8380417;
    localparam [22:0] N_INV = 23'd8347681;

    localparam [2:0] MODE_NTT     = 3'd0;
    localparam [2:0] MODE_INTT    = 3'd1;
    localparam [2:0] MODE_PW_MUL  = 3'd2;
    localparam [2:0] MODE_PW_MAC  = 3'd3;
    localparam [2:0] MODE_ADD     = 3'd4;
    localparam [2:0] MODE_SUB     = 3'd5;
    localparam [2:0] MODE_SHIFT_D = 3'd6;
    localparam [2:0] MODE_NEG     = 3'd7;

    localparam [2:0] ST_IDLE       = 3'd0;
    localparam [2:0] ST_NTT_RUN    = 3'd1;
    localparam [2:0] ST_NTT_DRAIN  = 3'd2;
    localparam [2:0] ST_SCALE_RUN  = 3'd3;
    localparam [2:0] ST_PW_RUN     = 3'd4;
    localparam [2:0] ST_MAC_RUN    = 3'd5;
    localparam [2:0] ST_SIMPLE_RUN = 3'd6;

    reg [2:0] state;
    reg [2:0] mode_r;
    reg [5:0] dst_r, sa_r, sb_r;

    // Beat / Phase control
    reg       phase;        // 0 = read, 1 = write (2-cycle beat for NTT/INTT/SCALE/PW/SIMPLE)
    reg [1:0] beat3;        // 0 = read a/b, 1 = read dst, 2 = write dst (3-cycle beat for MAC)

    // Loop indices
    reg [2:0] stage_idx;    // 0..7
    reg [7:0] bf_idx;       // 0..127 butterfly counter within stage
    reg [8:0] elem_idx;     // 0..256 element counter for linear modes
    reg [3:0] drain_cnt;
    reg       issuing;      // 1 while issuing reads in current stage/pass

    // Stage geometry for NTT (len = 128 >> stage_idx) and INTT (len = 1 << stage_idx)
    wire is_intt = (mode_r == MODE_INTT);
    wire [7:0] stg_len  = is_intt ? (8'd1 << stage_idx) : (8'd128 >> stage_idx);
    wire [7:0] mask_lo  = stg_len - 8'd1;
    wire [7:0] j_low    = bf_idx & mask_lo;
    wire [7:0] grp_num  = is_intt ? (bf_idx >> stage_idx) : (bf_idx >> (3'd7 - stage_idx));
    wire [7:0] j_start  = grp_num << (is_intt ? (stage_idx + 4'd1) : (4'd8 - stage_idx));
    wire [7:0] j_addr   = j_start | j_low;
    wire [7:0] jl_addr  = j_addr | stg_len;

    // Twiddle index m:
    // Forward NTT: stage s (0..7) has 2^s blocks, starting at m = 2^s + grp_num (1..255).
    // Inverse NTT: stage s (0..7) has 2^(7-s) blocks, going backward from m = 2^(8-s) - 1 - grp_num (255..1).
    wire [7:0] m_ntt  = (8'd1 << stage_idx) + grp_num;
    wire [7:0] m_intt = (8'd255 >> stage_idx) - grp_num;
    wire [7:0] rom_addr = is_intt ? m_intt : m_ntt;
    wire [22:0] rom_dout;

    mldsa_twiddle_rom u_tw_rom (
        .clk  (clk),
        .addr (rom_addr),
        .dout (rom_dout)
    );

    // Combinational add/sub helpers
    wire [22:0] pa_c = pa_dout[22:0];
    wire [22:0] pb_c = pb_dout[22:0];
    wire [22:0] ab_add, ab_sub;
    mldsa_mod_add u_ab_add (.a(pa_c), .b(pb_c), .res(ab_add));
    mldsa_mod_sub u_ab_sub (.a(pa_c), .b(pb_c), .res(ab_sub));
    wire [22:0] neg_z = (rom_dout == 23'd0) ? 23'd0 : (Q - rom_dout);

    // Pre-multiplier registered stage (stage 0 -> guarantees zero logic before DSP48E1)
    reg        rd_v;
    reg [7:0]  rd_j, rd_jl;
    reg [2:0]  rd_op;       // 0:NTT, 1:INTT, 2:SCALE/PWMUL, 3:MAC

    reg        mul_in_v;
    reg [22:0] mul_a_r, mul_b_r;

    wire        mul_out_v;
    wire [22:0] mul_res;

    mldsa_solinas_mul_pipe u_mul (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (mul_in_v),
        .a         (mul_a_r),
        .b         (mul_b_r),
        .out_valid (mul_out_v),
        .res       (mul_res)
    );

    // Sideband shift registers aligned with 4-stage Solinas multiplier (indices 0..3 -> 4 pops)
    // For NTT/INTT/SCALE/PW_MUL: mul_in_v captured at T+1 -> mul_out_v valid at T+5 (4 edges).
    // Sideband pushed at T+1 into [0] -> [1] at T+2 -> [2] at T+3 -> [3] at T+4 -> read at T+5!
    reg [22:0] sb_u  [0:3];
    reg [7:0]  sb_j  [0:3];
    reg [7:0]  sb_jl [0:3];
    reg [2:0]  sb_op [0:3];

    // Extra MAC dst capture (read on beat3==1, arrives at beat3==2 when mul is in stage 1)
    reg        mac_dst_rd_v;
    reg [22:0] mac_d [0:2];  // 3 registers align dst[i] with mul_out_v!

    // Post-multiplier combinational butterfly/MAC outputs
    wire [22:0] post_u_ntt, post_v_ntt, post_mac_sum;
    mldsa_mod_add u_post_add (.a(sb_u[3]), .b(mul_res), .res(post_u_ntt));
    mldsa_mod_sub u_post_sub (.a(sb_u[3]), .b(mul_res), .res(post_v_ntt));
    mldsa_mod_add u_mac_add  (.a(mac_d[2]), .b(mul_res), .res(post_mac_sum));

    // Registered writeback stage (zero logic into BRAM din!)
    reg        wb_v;
    reg        wb_dual;     // 1 for NTT/INTT (write both Port A and Port B)
    reg [7:0]  wb_j, wb_jl;
    reg [22:0] wb_u, wb_vdata;

    // Extra 1-cycle alignment register for MAC so writeback lands cleanly on beat3 == 2
    reg        mac_wb0_v, mac_wb1_v;
    reg [7:0]  mac_wb0_j, mac_wb1_j;
    reg [22:0] mac_wb0_val, mac_wb1_val;

    // Simple-mode (ADD/SUB/SHIFT_D/NEG) 3-beat registered pipeline (Read -> Compute FF -> Write)
    // Eliminates BRAM-to-BRAM combinational path for clean >100 MHz Artix-7 timing closure.
    reg        simp_rd_v;
    reg [7:0]  simp_rd_idx;
    reg        simp_wb_v;
    reg [7:0]  simp_wb_idx;
    reg [22:0] simp_wb_val;
    wire [22:0] simp_neg = (pa_c == 23'd0) ? 23'd0 : (Q - pa_c);
    wire [22:0] simp_shd = {pa_c[9:0], 13'd0};
    wire [22:0] simp_res = (mode_r == MODE_ADD)     ? ab_add   :
                           (mode_r == MODE_SUB)     ? ab_sub   :
                           (mode_r == MODE_SHIFT_D) ? simp_shd :
                                                      simp_neg;

    assign busy = (state != ST_IDLE);

    // Combinational BRAM port multiplexing
    always @(*) begin
        pa_en   = 1'b0;
        pa_we   = 1'b0;
        pa_addr = 14'd0;
        pa_din  = 24'd0;
        pb_en   = 1'b0;
        pb_we   = 1'b0;
        pb_addr = 14'd0;
        pb_din  = 24'd0;

        case (state)
            ST_NTT_RUN, ST_NTT_DRAIN: begin
                if (phase == 1'b0) begin
                    if (state == ST_NTT_RUN && issuing) begin
                        pa_en   = 1'b1;
                        pa_addr = {dst_r, j_addr};
                        pb_en   = 1'b1;
                        pb_addr = {dst_r, jl_addr};
                    end
                end else begin
                    if (wb_v) begin
                        pa_en   = 1'b1;
                        pa_we   = 1'b1;
                        pa_addr = {dst_r, wb_j};
                        pa_din  = {1'b0, wb_u};
                        pb_en   = 1'b1;
                        pb_we   = 1'b1;
                        pb_addr = {dst_r, wb_jl};
                        pb_din  = {1'b0, wb_vdata};
                    end
                end
            end

            ST_SCALE_RUN: begin
                if (phase == 1'b0) begin
                    if (issuing) begin
                        pa_en   = 1'b1;
                        pa_addr = {dst_r, elem_idx[7:0]};
                    end
                end else begin
                    if (wb_v) begin
                        pa_en   = 1'b1;
                        pa_we   = 1'b1;
                        pa_addr = {dst_r, wb_j};
                        pa_din  = {1'b0, wb_u};
                    end
                end
            end

            ST_PW_RUN: begin
                if (phase == 1'b0) begin
                    if (issuing) begin
                        pa_en   = 1'b1;
                        pa_addr = {sa_r, elem_idx[7:0]};
                        pb_en   = 1'b1;
                        pb_addr = {sb_r, elem_idx[7:0]};
                    end
                end else begin
                    if (wb_v) begin
                        pa_en   = 1'b1;
                        pa_we   = 1'b1;
                        pa_addr = {dst_r, wb_j};
                        pa_din  = {1'b0, wb_u};
                    end
                end
            end

            ST_MAC_RUN: begin
                if (beat3 == 2'd0) begin
                    if (issuing) begin
                        pa_en   = 1'b1;
                        pa_addr = {sa_r, elem_idx[7:0]};
                        pb_en   = 1'b1;
                        pb_addr = {sb_r, elem_idx[7:0]};
                    end
                end else if (beat3 == 2'd1) begin
                    if (rd_v) begin
                        pa_en   = 1'b1;
                        pa_addr = {dst_r, rd_j};
                    end
                end else begin
                    if (mac_wb1_v) begin
                        pa_en   = 1'b1;
                        pa_we   = 1'b1;
                        pa_addr = {dst_r, mac_wb1_j};
                        pa_din  = {1'b0, mac_wb1_val};
                    end
                end
            end

            ST_SIMPLE_RUN: begin
                if (beat3 == 2'd0) begin
                    if (issuing) begin
                        pa_en   = 1'b1;
                        pa_addr = {sa_r, elem_idx[7:0]};
                        if (mode_r == MODE_ADD || mode_r == MODE_SUB) begin
                            pb_en   = 1'b1;
                            pb_addr = {sb_r, elem_idx[7:0]};
                        end
                    end
                end else if (beat3 == 2'd2) begin
                    if (simp_wb_v) begin
                        pa_en   = 1'b1;
                        pa_we   = 1'b1;
                        pa_addr = {dst_r, simp_wb_idx};
                        pa_din  = {1'b0, simp_wb_val};
                    end
                end
            end

            default: ;
        endcase
    end

    integer k;

    always @(posedge clk) begin
        if (!rst_n) begin
            state        <= ST_IDLE;
            mode_r       <= 3'd0;
            dst_r        <= 6'd0;
            sa_r         <= 6'd0;
            sb_r         <= 6'd0;
            done         <= 1'b0;
            phase        <= 1'b0;
            beat3        <= 2'd0;
            stage_idx    <= 3'd0;
            bf_idx       <= 8'd0;
            elem_idx     <= 9'd0;
            drain_cnt    <= 4'd0;
            issuing      <= 1'b0;
            rd_v         <= 1'b0;
            rd_j         <= 8'd0;
            rd_jl        <= 8'd0;
            rd_op        <= 3'd0;
            mul_in_v     <= 1'b0;
            mul_a_r      <= 23'd0;
            mul_b_r      <= 23'd0;
            wb_v         <= 1'b0;
            wb_dual      <= 1'b0;
            wb_j         <= 8'd0;
            wb_jl        <= 8'd0;
            wb_u         <= 23'd0;
            wb_vdata     <= 23'd0;
            mac_dst_rd_v <= 1'b0;
            mac_wb0_v    <= 1'b0;
            mac_wb1_v    <= 1'b0;
            mac_wb0_j    <= 8'd0;
            mac_wb1_j    <= 8'd0;
            mac_wb0_val  <= 23'd0;
            mac_wb1_val  <= 23'd0;
            simp_rd_v    <= 1'b0;
            simp_rd_idx  <= 8'd0;
            simp_wb_v    <= 1'b0;
            simp_wb_idx  <= 8'd0;
            simp_wb_val  <= 23'd0;
            for (k = 0; k < 4; k = k + 1) begin
                sb_u[k]  <= 23'd0;
                sb_j[k]  <= 8'd0;
                sb_jl[k] <= 8'd0;
                sb_op[k] <= 3'd0;
            end
            for (k = 0; k < 3; k = k + 1)
                mac_d[k] <= 23'd0;
        end else begin
            done <= 1'b0;

            // Default pipeline advances
            rd_v         <= 1'b0;
            mul_in_v     <= 1'b0;
            wb_v         <= 1'b0;
            mac_dst_rd_v <= 1'b0;
            mac_wb0_v    <= 1'b0;
            mac_wb1_v    <= 1'b0;
            simp_rd_v    <= 1'b0;
            simp_wb_v    <= 1'b0;

            if (simp_rd_v) begin
                simp_wb_v   <= 1'b1;
                simp_wb_idx <= simp_rd_idx;
                simp_wb_val <= simp_res;
            end

            // Shift sideband registers every cycle
            for (k = 3; k > 0; k = k - 1) begin
                sb_u[k]  <= sb_u[k-1];
                sb_j[k]  <= sb_j[k-1];
                sb_jl[k] <= sb_jl[k-1];
                sb_op[k] <= sb_op[k-1];
            end
            mac_d[2] <= mac_d[1];
            mac_d[1] <= mac_d[0];
            if (mac_dst_rd_v)
                mac_d[0] <= pa_c;

            // Stage 0 -> Mul input registration
            if (rd_v) begin
                mul_in_v <= 1'b1;
                sb_j[0]  <= rd_j;
                sb_jl[0] <= rd_jl;
                sb_op[0] <= rd_op;
                case (rd_op)
                    3'd0: begin // Forward NTT
                        mul_a_r <= pb_c;
                        mul_b_r <= rom_dout;
                        sb_u[0] <= pa_c;
                    end
                    3'd1: begin // Inverse NTT
                        mul_a_r <= ab_sub;
                        mul_b_r <= neg_z;
                        sb_u[0] <= ab_add;
                    end
                    3'd2: begin // INTT N^-1 scale
                        mul_a_r <= pa_c;
                        mul_b_r <= N_INV;
                        sb_u[0] <= 23'd0;
                    end
                    default: begin // PW_MUL (3) or PW_MAC (4)
                        mul_a_r <= pa_c;
                        mul_b_r <= pb_c;
                        sb_u[0] <= 23'd0;
                    end
                endcase
                if (rd_op == 3'd4)
                    mac_dst_rd_v <= 1'b1;
            end

            // Mul output -> Writeback register
            if (mul_out_v) begin
                if (sb_op[3] == 3'd4) begin
                    mac_wb0_v   <= 1'b1;
                    mac_wb0_j   <= sb_j[3];
                    mac_wb0_val <= post_mac_sum;
                end else begin
                    wb_v  <= 1'b1;
                    wb_j  <= sb_j[3];
                    wb_jl <= sb_jl[3];
                    case (sb_op[3])
                        3'd0: begin
                            wb_dual  <= 1'b1;
                            wb_u     <= post_u_ntt;
                            wb_vdata <= post_v_ntt;
                        end
                        3'd1: begin
                            wb_dual  <= 1'b1;
                            wb_u     <= sb_u[3];
                            wb_vdata <= mul_res;
                        end
                        default: begin
                            wb_dual  <= 1'b0;
                            wb_u     <= mul_res;
                            wb_vdata <= 23'd0;
                        end
                    endcase
                end
            end

            // Extra 1-cycle register for MAC alignment onto beat3 == 2
            if (mac_wb0_v) begin
                mac_wb1_v   <= 1'b1;
                mac_wb1_j   <= mac_wb0_j;
                mac_wb1_val <= mac_wb0_val;
            end

            // Main control FSM
            case (state)
                ST_IDLE: if (start) begin
                    mode_r    <= mode;
                    dst_r     <= dst_slot;
                    sa_r      <= src_a_slot;
                    sb_r      <= src_b_slot;
                    phase     <= 1'b0;
                    beat3     <= 2'd0;
                    stage_idx <= 3'd0;
                    bf_idx    <= 8'd0;
                    elem_idx  <= 9'd0;
                    issuing   <= 1'b1;
                    case (mode)
                        MODE_NTT, MODE_INTT: state <= ST_NTT_RUN;
                        MODE_PW_MUL:         state <= ST_PW_RUN;
                        MODE_PW_MAC:         state <= ST_MAC_RUN;
                        default:             state <= ST_SIMPLE_RUN;
                    endcase
                end

                ST_NTT_RUN: begin
                    phase <= ~phase;
                    if (phase == 1'b0 && issuing) begin
                        rd_v  <= 1'b1;
                        rd_j  <= j_addr;
                        rd_jl <= jl_addr;
                        rd_op <= is_intt ? 3'd1 : 3'd0;
                        if (bf_idx == 8'd127) begin
                            issuing   <= 1'b0;
                            drain_cnt <= 4'd8;
                            state     <= ST_NTT_DRAIN;
                        end else begin
                            bf_idx <= bf_idx + 8'd1;
                        end
                    end
                end

                ST_NTT_DRAIN: begin
                    phase <= ~phase;
                    if (drain_cnt == 4'd0) begin
                        if (stage_idx == 3'd7) begin
                            if (is_intt) begin
                                elem_idx <= 9'd0;
                                issuing  <= 1'b1;
                                phase    <= 1'b0;
                                state    <= ST_SCALE_RUN;
                            end else begin
                                state <= ST_IDLE;
                                done  <= 1'b1;
                            end
                        end else begin
                            stage_idx <= stage_idx + 3'd1;
                            bf_idx    <= 8'd0;
                            issuing   <= 1'b1;
                            phase     <= 1'b0;
                            state     <= ST_NTT_RUN;
                        end
                    end else begin
                        drain_cnt <= drain_cnt - 4'd1;
                    end
                end

                ST_SCALE_RUN: begin
                    phase <= ~phase;
                    if (phase == 1'b0 && issuing) begin
                        rd_v  <= 1'b1;
                        rd_j  <= elem_idx[7:0];
                        rd_jl <= 8'd0;
                        rd_op <= 3'd2;
                        if (elem_idx == 9'd255) begin
                            issuing   <= 1'b0;
                            drain_cnt <= 4'd8;
                        end else begin
                            elem_idx <= elem_idx + 9'd1;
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

                ST_PW_RUN: begin
                    phase <= ~phase;
                    if (phase == 1'b0 && issuing) begin
                        rd_v  <= 1'b1;
                        rd_j  <= elem_idx[7:0];
                        rd_jl <= 8'd0;
                        rd_op <= 3'd3;
                        if (elem_idx == 9'd255) begin
                            issuing   <= 1'b0;
                            drain_cnt <= 4'd8;
                        end else begin
                            elem_idx <= elem_idx + 9'd1;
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

                ST_MAC_RUN: begin
                    beat3 <= (beat3 == 2'd2) ? 2'd0 : (beat3 + 2'd1);
                    if (beat3 == 2'd0 && issuing) begin
                        rd_v  <= 1'b1;
                        rd_j  <= elem_idx[7:0];
                        rd_jl <= 8'd0;
                        rd_op <= 3'd4;
                        if (elem_idx == 9'd255) begin
                            issuing   <= 1'b0;
                            drain_cnt <= 4'd9;
                        end else begin
                            elem_idx <= elem_idx + 9'd1;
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

                ST_SIMPLE_RUN: begin
                    beat3 <= (beat3 == 2'd2) ? 2'd0 : (beat3 + 2'd1);
                    if (beat3 == 2'd0) begin
                        if (issuing) begin
                            simp_rd_v   <= 1'b1;
                            simp_rd_idx <= elem_idx[7:0];
                            if (elem_idx == 9'd255)
                                issuing <= 1'b0;
                            else
                                elem_idx <= elem_idx + 9'd1;
                        end else if (!simp_rd_v && !simp_wb_v) begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
