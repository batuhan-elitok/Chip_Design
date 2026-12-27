import sys,random
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'scripts'))
from vector_io import vector_file, check_or_write
ROOT=Path(__file__).resolve().parents[1];sys.path.insert(0,str(ROOT/'model'))
from ntt import Q,N,G,direct_ntt
rng=random.Random(203)
def unit(i):return [int(j==i) for j in range(N)]
def randpoly():return [rng.randrange(Q) for _ in range(N)]
def generate():
    d=ROOT/'tb/vectors';d.mkdir(exist_ok=True)
    polys=[[0]*N,[Q-1]*N,list(range(N)),[0,Q-1]*128]+[unit(i) for i in (0,1,127,128,255)]+[randpoly() for _ in range(15)]
    with vector_file((d/'ntt.txt')) as f:
        for p in polys:
            y=direct_ntt(p)
            for inv,x,r in ((0,p,y),(1,y,p)):
                f.write(str(inv)+'\n');f.write(' '.join(map(str,x))+'\n');f.write(' '.join(map(str,r))+'\n')
    with vector_file((d/'arithmetic.txt')) as f:
        for i in range(4096):
            a,b,c,e,z=(rng.randrange(Q) for _ in range(5)) if i>=216 else (([0,1,2,Q//2,Q-2,Q-1][(i//36)%6]),([0,1,2,Q//2,Q-2,Q-1][(i//6)%6]),0,Q-1,([0,1,2,Q//2,Q-2,Q-1][i%6]))
            inv=i%2; k=i%128
            y0,y1=((a+b)%Q,(b-a)*z%Q) if inv else ((a+b*z)%Q,(a-b*z)%Q)
            p0=(a*c+b*e*G[k])%Q;p1=(a*e+b*c)%Q
            f.write(' '.join(map(str,[a,b,c,e,z,inv,k,a*b%Q,y0,y1,p0,p1]))+'\n')
    print(f'Generated {2*len(polys)} NTT/INTT blocks and 4096 arithmetic rows')
if __name__=='__main__':generate()
