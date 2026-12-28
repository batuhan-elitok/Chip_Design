`timescale 1ns/1ps
`default_nettype none
module tb_mod_arith;
    localparam [22:0] Q = 23'd8380417;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         in_valid = 1'b0;
    reg  [22:0] a = 23'd0, b = 23'd0;
    wire [22:0] add_res, sub_res, mul_res;
    wire        mul_out_valid;

    always #5 clk = ~clk;

    mldsa_mod_add u_add (.a(a), .b(b), .res(add_res));
    mldsa_mod_sub u_sub (.a(a), .b(b), .res(sub_res));
    mldsa_solinas_mul_pipe u_mul (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (in_valid),
        .a         (a),
        .b         (b),
        .out_valid (mul_out_valid),
        .res       (mul_res)
    );

    reg [22:0] exp_q [0:3];
    reg [3:0]  exp_v;
    integer i, j, checked;
    reg [63:0] rng;
    reg [22:0] edges [0:9];
    reg [63:0] prod64;
    reg [22:0] exp_add, exp_sub, exp_mul;

    function [63:0] next_rng;
        input [63:0] s;
        reg [63:0] x;
        begin
            x = s;
            x = x ^ (x << 13);
            x = x ^ (x >> 7);
            x = x ^ (x << 17);
            next_rng = x;
        end
    endfunction

    task drive_pair;
        input [22:0] va;
        input [22:0] vb;
        begin
            @(negedge clk);
            a        = va;
            b        = vb;
            in_valid = 1'b1;
            #1;
            exp_add = (({1'b0, va} + {1'b0, vb}) >= {1'b0, Q}) ? (va + vb - Q) : (va + vb);
            exp_sub = (va >= vb) ? (va - vb) : (va + Q - vb);
            if (add_res !== exp_add) begin
                $display("FAIL mod_add: a=%0d b=%0d got=%0d exp=%0d", va, vb, add_res, exp_add);
                $fatal(1);
            end
            if (sub_res !== exp_sub) begin
                $display("FAIL mod_sub: a=%0d b=%0d got=%0d exp=%0d", va, vb, sub_res, exp_sub);
                $fatal(1);
            end
            prod64  = ({41'd0, va} * {41'd0, vb}) % 64'd8380417;
            exp_mul = prod64[22:0];

            @(posedge clk);
            #1;
            exp_q[3] = exp_q[2]; exp_q[2] = exp_q[1]; exp_q[1] = exp_q[0]; exp_q[0] = exp_mul;
            exp_v    = {exp_v[2:0], 1'b1};
            if (exp_v[3]) begin
                if (!mul_out_valid || mul_res !== exp_q[3]) begin
                    $display("FAIL solinas_mul: got=%0d (v=%0b) exp=%0d", mul_res, mul_out_valid, exp_q[3]);
                    $fatal(1);
                end
                checked = checked + 1;
            end
        end
    endtask

    initial begin
        edges[0] = 23'd0;
        edges[1] = 23'd1;
        edges[2] = 23'd2;
        edges[3] = 23'd1753;
        edges[4] = 23'd8191;
        edges[5] = 23'd8192;
        edges[6] = 23'd4190208;
        edges[7] = 23'd8347681;
        edges[8] = 23'd8380415;
        edges[9] = 23'd8380416;

        checked = 0;
        exp_v   = 4'd0;
        rng     = 64'h1234_5678_9ABC_DEF1;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        for (i = 0; i < 10; i = i + 1)
            for (j = 0; j < 10; j = j + 1)
                drive_pair(edges[i], edges[j]);

        for (i = 0; i < 2000; i = i + 1) begin
            rng = next_rng(rng);
            a   = rng[22:0] % Q;
            rng = next_rng(rng);
            b   = rng[22:0] % Q;
            drive_pair(a, b);
        end

        // Drain pipeline
        for (i = 0; i < 3; i = i + 1) begin
            @(negedge clk);
            in_valid = 1'b0;
            @(posedge clk);
            #1;
            exp_q[3] = exp_q[2]; exp_q[2] = exp_q[1]; exp_q[1] = exp_q[0]; exp_q[0] = 23'd0;
            exp_v    = {exp_v[2:0], 1'b0};
            if (exp_v[3]) begin
                if (!mul_out_valid || mul_res !== exp_q[3]) begin
                    $display("FAIL solinas_mul drain: got=%0d exp=%0d", mul_res, exp_q[3]);
                    $fatal(1);
                end
                checked = checked + 1;
            end
        end

        if (checked != 2100) begin
            $display("FAIL tb_mod_arith: checked=%0d expected 2100", checked);
            $fatal(1);
        end
        $display("PASS tb_mod_arith: %0d back-to-back Solinas mul + add/sub vectors verified!", checked);
        $finish;
    end
endmodule
`default_nettype wire
