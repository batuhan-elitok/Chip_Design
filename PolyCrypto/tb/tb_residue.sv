`timescale 1ns/1ps
module tb_residue;
    reg [11:0] a,b,c,d,z;
    reg inv;
    reg [6:0] k;
    wire [11:0] prod[0:3],y0[0:3],y1[0:3],p0[0:3],p1[0:3];
    genvar g;
    generate for(g=0;g<4;g=g+1) begin: impl
        residue_mul #(.IMPL(g)) m(a,b,prod[g]);
        butterfly #(.IMPL(g)) bf(inv,a,b,z,y0[g],y1[g]);
        basecase_mul #(.IMPL(g)) bc(a,b,c,d,k,p0[g],p1[g]);
    end endgenerate
    integer f,n,i,s,ai,bi,ci,di,zi,ii,ki,ep,e0,e1,ec0,ec1;
    initial begin
        f=$fopen("tb/vectors/arithmetic.txt","r"); if(!f) $fatal(1,"open vectors");
        for(n=0;n<4096;n=n+1) begin
            s=$fscanf(f,"%d %d %d %d %d %d %d %d %d %d %d %d",ai,bi,ci,di,zi,ii,ki,ep,e0,e1,ec0,ec1);
            if(s!=12) $fatal(1,"vector parse %0d",n);
            a=ai;b=bi;c=ci;d=di;z=zi;inv=ii;k=ki; #1;
            for(i=0;i<4;i=i+1)
                if(prod[i]!==ep[11:0] || y0[i]!==e0[11:0] || y1[i]!==e1[11:0] || p0[i]!==ec0[11:0] || p1[i]!==ec1[11:0])
                    $fatal(1,"arithmetic row=%0d impl=%0d",n,i);
        end
        $fclose(f);$display("PASS RTL arithmetic 4096 rows x 4 reducers x 5 coefficients");$finish;
    end
endmodule
