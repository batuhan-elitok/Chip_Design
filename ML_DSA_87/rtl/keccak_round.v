`timescale 1ns/1ps
`default_nettype none
// Combinational Keccak-f[1600] single round (Theta, Rho, Pi, Chi, Iota). Lane x+5*y.
module keccak_round (
    input  wire [1599:0] state_in,
    input  wire [4:0]    round_idx,
    output wire [1599:0] state_out
);
    reg [63:0] rc;
    always @(*) begin
        case (round_idx)
            5'd0:  rc = 64'h0000000000000001;
            5'd1:  rc = 64'h0000000000008082;
            5'd2:  rc = 64'h800000000000808a;
            5'd3:  rc = 64'h8000000080008000;
            5'd4:  rc = 64'h000000000000808b;
            5'd5:  rc = 64'h0000000080000001;
            5'd6:  rc = 64'h8000000080008081;
            5'd7:  rc = 64'h8000000000008009;
            5'd8:  rc = 64'h000000000000008a;
            5'd9:  rc = 64'h0000000000000088;
            5'd10: rc = 64'h0000000080008009;
            5'd11: rc = 64'h000000008000000a;
            5'd12: rc = 64'h000000008000808b;
            5'd13: rc = 64'h800000000000008b;
            5'd14: rc = 64'h8000000000008089;
            5'd15: rc = 64'h8000000000008003;
            5'd16: rc = 64'h8000000000008002;
            5'd17: rc = 64'h8000000000000080;
            5'd18: rc = 64'h000000000000800a;
            5'd19: rc = 64'h800000008000000a;
            5'd20: rc = 64'h8000000080008081;
            5'd21: rc = 64'h8000000000008080;
            5'd22: rc = 64'h0000000080000001;
            5'd23: rc = 64'h8000000080008008;
            default: rc = 64'd0;
        endcase
    end

    wire [63:0] a0  = state_in[   0 +: 64];
    wire [63:0] a1  = state_in[  64 +: 64];
    wire [63:0] a2  = state_in[ 128 +: 64];
    wire [63:0] a3  = state_in[ 192 +: 64];
    wire [63:0] a4  = state_in[ 256 +: 64];
    wire [63:0] a5  = state_in[ 320 +: 64];
    wire [63:0] a6  = state_in[ 384 +: 64];
    wire [63:0] a7  = state_in[ 448 +: 64];
    wire [63:0] a8  = state_in[ 512 +: 64];
    wire [63:0] a9  = state_in[ 576 +: 64];
    wire [63:0] a10 = state_in[ 640 +: 64];
    wire [63:0] a11 = state_in[ 704 +: 64];
    wire [63:0] a12 = state_in[ 768 +: 64];
    wire [63:0] a13 = state_in[ 832 +: 64];
    wire [63:0] a14 = state_in[ 896 +: 64];
    wire [63:0] a15 = state_in[ 960 +: 64];
    wire [63:0] a16 = state_in[1024 +: 64];
    wire [63:0] a17 = state_in[1088 +: 64];
    wire [63:0] a18 = state_in[1152 +: 64];
    wire [63:0] a19 = state_in[1216 +: 64];
    wire [63:0] a20 = state_in[1280 +: 64];
    wire [63:0] a21 = state_in[1344 +: 64];
    wire [63:0] a22 = state_in[1408 +: 64];
    wire [63:0] a23 = state_in[1472 +: 64];
    wire [63:0] a24 = state_in[1536 +: 64];

    wire [63:0] c0 = a0 ^ a5 ^ a10 ^ a15 ^ a20;
    wire [63:0] c1 = a1 ^ a6 ^ a11 ^ a16 ^ a21;
    wire [63:0] c2 = a2 ^ a7 ^ a12 ^ a17 ^ a22;
    wire [63:0] c3 = a3 ^ a8 ^ a13 ^ a18 ^ a23;
    wire [63:0] c4 = a4 ^ a9 ^ a14 ^ a19 ^ a24;

    wire [63:0] d0 = c4 ^ {c1[62:0], c1[63]};
    wire [63:0] d1 = c0 ^ {c2[62:0], c2[63]};
    wire [63:0] d2 = c1 ^ {c3[62:0], c3[63]};
    wire [63:0] d3 = c2 ^ {c4[62:0], c4[63]};
    wire [63:0] d4 = c3 ^ {c0[62:0], c0[63]};

    wire [63:0] t0  = a0  ^ d0; wire [63:0] b0  = t0;
    wire [63:0] t1  = a1  ^ d1; wire [63:0] b10 = {t1[62:0],  t1[63]};
    wire [63:0] t2  = a2  ^ d2; wire [63:0] b20 = {t2[1:0],   t2[63:2]};
    wire [63:0] t3  = a3  ^ d3; wire [63:0] b5  = {t3[35:0],  t3[63:36]};
    wire [63:0] t4  = a4  ^ d4; wire [63:0] b15 = {t4[36:0],  t4[63:37]};
    wire [63:0] t5  = a5  ^ d0; wire [63:0] b16 = {t5[27:0],  t5[63:28]};
    wire [63:0] t6  = a6  ^ d1; wire [63:0] b1  = {t6[19:0],  t6[63:20]};
    wire [63:0] t7  = a7  ^ d2; wire [63:0] b11 = {t7[57:0],  t7[63:58]};
    wire [63:0] t8  = a8  ^ d3; wire [63:0] b21 = {t8[8:0],   t8[63:9]};
    wire [63:0] t9  = a9  ^ d4; wire [63:0] b6  = {t9[43:0],  t9[63:44]};
    wire [63:0] t10 = a10 ^ d0; wire [63:0] b7  = {t10[60:0], t10[63:61]};
    wire [63:0] t11 = a11 ^ d1; wire [63:0] b17 = {t11[53:0], t11[63:54]};
    wire [63:0] t12 = a12 ^ d2; wire [63:0] b2  = {t12[20:0], t12[63:21]};
    wire [63:0] t13 = a13 ^ d3; wire [63:0] b12 = {t13[38:0], t13[63:39]};
    wire [63:0] t14 = a14 ^ d4; wire [63:0] b22 = {t14[24:0], t14[63:25]};
    wire [63:0] t15 = a15 ^ d0; wire [63:0] b23 = {t15[22:0], t15[63:23]};
    wire [63:0] t16 = a16 ^ d1; wire [63:0] b8  = {t16[18:0], t16[63:19]};
    wire [63:0] t17 = a17 ^ d2; wire [63:0] b18 = {t17[48:0], t17[63:49]};
    wire [63:0] t18 = a18 ^ d3; wire [63:0] b3  = {t18[42:0], t18[63:43]};
    wire [63:0] t19 = a19 ^ d4; wire [63:0] b13 = {t19[55:0], t19[63:56]};
    wire [63:0] t20 = a20 ^ d0; wire [63:0] b14 = {t20[45:0], t20[63:46]};
    wire [63:0] t21 = a21 ^ d1; wire [63:0] b24 = {t21[61:0], t21[63:62]};
    wire [63:0] t22 = a22 ^ d2; wire [63:0] b9  = {t22[2:0],  t22[63:3]};
    wire [63:0] t23 = a23 ^ d3; wire [63:0] b19 = {t23[7:0],  t23[63:8]};
    wire [63:0] t24 = a24 ^ d4; wire [63:0] b4  = {t24[49:0], t24[63:50]};

    assign state_out[   0 +: 64] = b0  ^ ((~b1)  & b2)  ^ rc;
    assign state_out[  64 +: 64] = b1  ^ ((~b2)  & b3);
    assign state_out[ 128 +: 64] = b2  ^ ((~b3)  & b4);
    assign state_out[ 192 +: 64] = b3  ^ ((~b4)  & b0);
    assign state_out[ 256 +: 64] = b4  ^ ((~b0)  & b1);
    assign state_out[ 320 +: 64] = b5  ^ ((~b6)  & b7);
    assign state_out[ 384 +: 64] = b6  ^ ((~b7)  & b8);
    assign state_out[ 448 +: 64] = b7  ^ ((~b8)  & b9);
    assign state_out[ 512 +: 64] = b8  ^ ((~b9)  & b5);
    assign state_out[ 576 +: 64] = b9  ^ ((~b5)  & b6);
    assign state_out[ 640 +: 64] = b10 ^ ((~b11) & b12);
    assign state_out[ 704 +: 64] = b11 ^ ((~b12) & b13);
    assign state_out[ 768 +: 64] = b12 ^ ((~b13) & b14);
    assign state_out[ 832 +: 64] = b13 ^ ((~b14) & b10);
    assign state_out[ 896 +: 64] = b14 ^ ((~b10) & b11);
    assign state_out[ 960 +: 64] = b15 ^ ((~b16) & b17);
    assign state_out[1024 +: 64] = b16 ^ ((~b17) & b18);
    assign state_out[1088 +: 64] = b17 ^ ((~b18) & b19);
    assign state_out[1152 +: 64] = b18 ^ ((~b19) & b15);
    assign state_out[1216 +: 64] = b19 ^ ((~b15) & b16);
    assign state_out[1280 +: 64] = b20 ^ ((~b21) & b22);
    assign state_out[1344 +: 64] = b21 ^ ((~b22) & b23);
    assign state_out[1408 +: 64] = b22 ^ ((~b23) & b24);
    assign state_out[1472 +: 64] = b23 ^ ((~b24) & b20);
    assign state_out[1536 +: 64] = b24 ^ ((~b20) & b21);
endmodule
`default_nettype wire
