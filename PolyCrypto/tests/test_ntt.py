import sys,random,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'model'))
from ntt import *
from cycle_model import Core
rng=random.Random(3329)
def randpoly():return [rng.randrange(Q) for _ in range(N)]
def unit(i):return [int(j==i) for j in range(N)]

def main():
    rom=(ROOT/'rtl/twiddle_rom.v').read_text()
    table={int(i):int(v) for i,v in re.findall(r"8'd(\d+): z=12'd(\d+)",rom)}
    assert len(table)==256 and [table[i] for i in range(256)]==Z+G
    assert pow(17,128,Q)==Q-1 and pow(17,256,Q)==1 and pow(128,-1,Q)==3303
    print('PASS 256 RTL ROM constants against mathematical powers; root and inverse checks')
    polys=[[0]*N,[Q-1]*N,list(range(N)),[0,Q-1]*128]+[unit(i) for i in range(N)]+[randpoly() for _ in range(64)]
    for p in polys:
        expected=direct_ntt(p)
        for impl in range(4):
            assert transform(p,impl=impl)==expected
            assert transform(expected,True,impl)==p
    print(f'PASS {len(polys)*4} direct NTT comparisons and {len(polys)*4} INTT roundtrips, all 4 reducers')
    pairs=[(unit(255),unit(1)),(unit(0),randpoly()),([0]*N,randpoly()),([Q-1]*N,[Q-1]*N)]+[(randpoly(),randpoly()) for _ in range(64)]
    for a,b in pairs:
        oracle=schoolbook(a,b)
        for impl in range(4): assert poly_mul(a,b,impl)==oracle
    print(f'PASS {len(pairs)*4} polynomial products against independent negacyclic schoolbook')
    n=0
    for _ in range(10000):
        u,v,z=(rng.randrange(Q) for _ in range(3))
        for inv in (False,True):
            expected=((u+v)%Q,z*(v-u)%Q) if inv else ((u+z*v)%Q,(u-z*v)%Q)
            for impl in range(4): assert butterfly(u,v,z,inv,impl)==expected;n+=1
    print(f'PASS {n} butterfly comparisons')
    for p in ([0]*255,[0]*255+[Q],[-1]+[0]*255):
        try: transform(p);raise AssertionError('invalid accepted')
        except ValueError:pass
    print('PASS 3 invalid polynomial rejection cases')
    # FSM transaction and exact cycle checks, plus reset in each state.
    count=0; stalls=0
    for impl in range(4):
        core=Core(impl)
        for inv in (False,True):
            for case in range(10):
                p=randpoly(); expected=transform(p,inv,0)
                core.tick(start=True);assert core.loaded==0
                for x in p:
                    if rng.randrange(4)==0:core.tick()
                    assert core.signals()[0];core.tick(load=True,data=x)
                assert core.signals()[1] and not core.signals()[0]
                core.tick(load=True,data=4095);assert core.loaded==256
                core.tick(start=True,inverse=inv)
                elapsed=0; first=None; got=[]; extra=0
                while not core.done:
                    lr,sr,busy,valid,data,idx,*_=core.signals()
                    assert busy and not lr and not sr
                    ready=case==0 or rng.randrange(4)!=0
                    if valid:
                        if first is None:first=elapsed
                        if ready:assert idx==len(got);got.append(data)
                        else:extra+=1;stalls+=1
                    before=core.signals(); core.tick(load=True,data=4095,start=True,inverse=not inv,ready=ready);elapsed+=1
                    if valid and not ready:assert core.signals()[:6]==before[:6]
                    assert elapsed<6000
                assert got==expected and first==(3457 if inv else 2689)
                assert elapsed==(3968 if inv else 3200)+extra
                assert core.signals()[0] and not core.error
                count+=1
        for bad in (3329,4095):
            for i in range(256):core.tick(load=True,data=bad if i==127 else 0)
            core.tick(start=True);assert core.done and core.error and core.signals()[0]
    print(f'PASS {count} FSM block transactions with {stalls} stalled output cycles; 8 bad blocks rejected')
    phases=['LOAD','RD','EX','WR','SCALE_RD','SCALE_EX','SCALE_WR','OUT_RD','OUT_WAIT']
    for phase in phases:
        core=Core()
        if phase=='LOAD':core.tick(load=True,data=7)
        else:
            for _ in range(256):core.tick(load=True,data=1)
            core.tick(start=True,inverse=True)
            for _ in range(4000):
                if core.state==phase:break
                core.tick(ready=True)
            assert core.state==phase
        core.tick(reset=True);assert core.signals()==(True,False,False,False,0,0,False,False)
        for i in range(256):core.tick(load=True,data=int(i==0))
        core.tick(start=True);got=[]
        while not core.done:
            if core.signals()[3]:got.append(core.signals()[4])
            core.tick(ready=True)
        assert got==direct_ntt(unit(0))
    print('PASS reset/recovery in all 9 FSM states (model)')
    print('ALL NTT MODEL TESTS PASSED')
if __name__=='__main__':main()
