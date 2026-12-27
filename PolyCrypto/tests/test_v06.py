import sys,random,hashlib
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'scripts'))
from vector_io import vector_file, check_or_write
ROOT=Path(__file__).resolve().parents[1];sys.path.insert(0,str(ROOT/'model'))
from ntt import Q,schoolbook
from poly_cycle import PolyCore
from sponge_cycle import Sponge
from keccak import MODES,sponge
rng=random.Random(606)
def rp():return [rng.randrange(Q) for _ in range(256)]
def unit(i):return [int(j==i) for j in range(256)]
def poly_run(c,a,b,expected,stalls=True):
    c.tick(start=True);assert c.signals()[0]
    for i,x in enumerate(a+b):
        if i%17==0:c.tick()
        assert c.signals()[0];c.tick(load=True,data=x)
    assert c.signals()[1];c.tick(load=True,data=4095);c.tick(start=True)
    got=[];cy=stall=0
    while not c.done:
        lr,sr,busy,v,x,i,*_=c.signals();assert busy and not lr and not sr
        ready=not stalls or rng.randrange(4)!=0
        if v:
            assert i==len(got) and x==expected[i]
            if ready:got.append(x)
            else:stall+=1
        c.tick(load=True,data=4095,start=True,ready=ready);cy+=1;assert cy<15000
        if v and not ready:assert c.signals()[3:6]==(v,x,i)
    assert got==expected and not c.error and cy==11779+stall
    c.tick();assert not c.done
    return stall

def oracle(mode,msg,n):
    h=getattr(hashlib,mode)(msg);return h.digest(n) if mode.startswith('shake') else h.digest()
def sponge_run(c,mode,msg,n,ref,stalls=True):
    rate,_,_=MODES[mode];c.tick(start=True,mode=mode,msg_len=len(msg),xof_len=n)
    i=0;got=bytearray();cy=bubbles=stalled=0
    while not c.done:
        sr,ir,ov,od,_=c.signals();assert not sr
        iv=not stalls or rng.randrange(5)!=0;ready=not stalls or rng.randrange(4)!=0
        data=msg[i] if ir and i<len(msg) else 0xff
        if ir:
            if iv:i+=1
            else:bubbles+=1
        if ov:
            assert od==ref[len(got)]
            if ready:got.append(od)
            else:stalled+=1
        c.tick(start=True,mode='sha3_512',msg_len=9,xof_len=7,valid=iv,data=data,ready=ready);cy+=1
        if ov and not ready:assert c.signals()[2:4]==(ov,od)
        assert cy<10000
    assert i==len(msg) and got==ref and c.signals()[0] and not any(c.s)
    expected=len(msg)+1+24*(len(msg)//rate+1+max(0,(len(ref)-1)//rate))+len(ref)
    assert cy==expected+bubbles+stalled,(cy,expected,bubbles,stalled)
    return bubbles,stalled

def main():
    d=ROOT/'tb/vectors';d.mkdir(exist_ok=True)
    pairs=[([0]*256,rp()),(unit(0),rp()),(unit(255),unit(1)),([Q-1]*256,[Q-1]*256),(list(range(256)),[0,Q-1]*128)]+[(rp(),rp()) for _ in range(15)]
    total_stall=0
    with vector_file((d/'poly.txt')) as f:
        f.write(f'{len(pairs)}\n')
        for j,(a,b) in enumerate(pairs):
            ref=schoolbook(a,b)
            for p in (a,b,ref):f.write(' '.join(map(str,p))+'\n')
            for impl in range(4):total_stall+=poly_run(PolyCore(impl),a,b,ref,j!=0)
    print(f'PASS polynomial scheduler: {len(pairs)*4} full transactions vs schoolbook; {total_stall} stalled output cycles; 11779 clocks baseline')
    # Reject and reset, then verify clean recovery on same object.
    c=PolyCore();bad=a.copy();bad[0]=4095
    for x in bad+b:c.tick(load=True,data=x)
    c.tick(start=True);assert c.done and c.error and c.signals()[0]
    for target in ('LOAD','FEED','LAUNCH','DRAIN','PRODUCT'):
        c.reset()
        if target=='LOAD':c.tick(load=True,data=1)
        else:
            for x in a+b:c.tick(load=True,data=x)
            c.tick(start=True)
            for _ in range(12000):
                if c.state==target:break
                c.tick(ready=True)
            assert c.state==target
        c.tick(reset=True);assert c.signals()[0] and not c.done
        poly_run(c,unit(0),b,b,False)
    print('PASS polynomial invalid-block rejection and reset/recovery in 5 wrapper states')
    vectors=[];count=0;ib=ob=0;c=Sponge()
    for mode,(rate,_,fixed) in MODES.items():
        sizes=[0,1,2,3,rate-2,rate-1,rate,rate+1,2*rate-1,2*rate,2*rate+1,3*rate+5]+[rng.randrange(700) for _ in range(22)]
        for j,l in enumerate(sizes):
            msg=bytes(rng.randrange(256) for _ in range(l))
            if j==3:msg=b'abc'
            ns=[0,1,rate-1,rate,rate+1,2*rate,2*rate+1,500] if fixed is None else [fixed]
            for n in ns:
                ref=oracle(mode,msg,n);assert sponge(mode,msg,n)==ref
                x,y=sponge_run(c,mode,msg,n,ref,j!=0);ib+=x;ob+=y;count+=1
                if j<12:vectors.append((list(MODES).index(mode),msg,n,ref))
    print(f'PASS SHA3/SHAKE: {count} digest/XOF cases vs hashlib (algorithm + cycle model); {ib} input bubbles, {ob} output stalls')
    for target in ('IDLE','ABSORB','PAD','PERM','SQUEEZE'):
        c.reset()
        if target!='IDLE':c.tick(start=True,mode='shake_128',msg_len=2,xof_len=3)
        for _ in range(100):
            if c.state==target:break
            c.tick(valid=True,data=1,ready=False)
        assert c.state==target;c.tick(reset=True);assert c.signals()[0] and not any(c.s)
        sponge_run(c,'sha3_256',b'abc',0,hashlib.sha3_256(b'abc').digest(),False)
    print('PASS SHA3/SHAKE reset/recovery in all 5 states; SHAKE zero output and exact-rate padding covered')
    with vector_file((d/'hash.txt')) as f:
        f.write(f'{len(vectors)}\n')
        for mode,msg,n,ref in vectors:
            f.write(f'{mode} {len(msg)} {n} {len(ref)}\n');f.write(' '.join(map(str,msg))+'\n');f.write(' '.join(map(str,ref))+'\n')
    print(f'Generated {len(pairs)} polynomial and {len(vectors)} hash RTL vectors (unexecuted until HDL simulator available)')
if __name__=='__main__':main()
