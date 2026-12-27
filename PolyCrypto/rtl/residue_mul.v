`timescale 1ns/1ps
// Canonical operands 0..3328. Combinational candidates, not benchmark results.
// 0: modulo baseline; 1: Barrett; 2: shift/add Barrett; 3: normal-domain Montgomery.
module residue_mul #(parameter integer IMPL=1)(
    input wire [11:0] a,b, output wire [11:0] r
);
    wire [23:0] x = a*b;
    function [11:0] redc;
        input [23:0] v;
        reg [31:0] mv;
        reg [15:0] m;
        reg [27:0] mq;
        reg [28:0] s;
        reg [12:0] t;
        begin
            mv = v[15:0]*16'd3327;
            m = mv[15:0];
            mq = m*12'd3329;
            s = {5'b0,v}+{1'b0,mq};
            t = s[28:16];
            redc = (t>=13'd3329) ? t-13'd3329 : t;
        end
    endfunction
    generate
        if(IMPL==0) begin: g_ref
            assign r=x%24'd3329;
        end else if(IMPL==3) begin: g_mont
            wire [11:0] y=redc(x);
            wire [23:0] converted=y*12'd1353;
            assign r=redc(converted);
        end else begin: g_barrett
            wire [36:0] xx={13'b0,x};
            wire [36:0] recip;
            if(IMPL==2) begin: g_shift
                assign recip=(xx<<12)+(xx<<9)+(xx<<8)+(xx<<7)+(xx<<5)+(xx<<3)+(xx<<2)+(xx<<1)+xx;
            end else begin: g_const
                assign recip=x*13'd5039;
            end
            wire [12:0] qhat=recip[36:24];
            wire [24:0] qhat_ext={12'b0,qhat};
            wire [24:0] qtimes;
            if(IMPL==2) begin: g_q_shift
                assign qtimes=(qhat_ext<<11)+(qhat_ext<<10)+(qhat_ext<<8)+qhat_ext;
            end else begin: g_q_const
                assign qtimes=qhat*12'd3329;
            end
            wire [24:0] remn={1'b0,x}-qtimes;
            wire [24:0] corr=(remn>=25'd3329)?remn-25'd3329:remn;
            assign r=corr[11:0];
        end
    endgenerate
endmodule
