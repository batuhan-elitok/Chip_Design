import sys,random,hashlib,collections
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'scripts'))
from vector_io import vector_file, check_or_write
from fractions import Fraction
P=Path(__file__).resolve().parents[1];sys.path.insert(0,str(P/'model'))
from mlkem_aux import *
from aux_cycle import Sampler,Codec,reciprocal
from sponge_cycle import Sponge
from keccak import sponge
rng=random.Random(707203)
def randbytes(n):return bytes(rng.randrange(256) for _ in range(n))
def roundhalf(f):return (2*f.numerator+f.denominator)//(2*f.denominator)
def bitpack(a,d):
    bits=[(x>>i)&1 for x in a for i in range(d)]
    return bytes(sum(bits[i+j]<<j for j in range(8)) for i in range(0,len(bits),8))
def independent_sample(data,cbd):
    if cbd:
        bits=[(x>>i)&1 for x in data for i in range(8)]
        return [(sum(bits[i:i+2])-sum(bits[i+2:i+4]))%Q for i in range(0,1024,4)]
    v=int.from_bytes(data,'little');out=[(v>>i)&4095 for i in range(0,6720,12) if (v>>i)&4095<Q]
    return out[:256] if len(out)>=256 else []

def drive_sampler(src,cbd,seed=False,stall=True):
    s=Sampler();s.tick(start=True,cbd=cbd);h=Sponge() if seed else None
    if h:h.tick(start=True,mode='shake_256' if cbd else 'shake_128',msg_len=len(src),xof_len=128 if cbd else 840)
    i=cycles=ib=ob=0;out=[]
    while not s.done:
        ir,ov,val=s.signals();ready=not stall or rng.randrange(5)!=0;valid=i<len(src) and (not stall or rng.randrange(5)!=0)
        data=src[i] if i<len(src) else 0
        if ov:
            if ready:out.append(val)
            else:ob+=1
        if h:
            _,hi,ho,hd,_=h.signals();h.tick(valid=valid,data=data,ready=ir);s.tick(valid=ho,data=hd,ready=ready)
            if hi and valid:i+=1
            elif hi:ib+=1
        else:
            s.tick(valid=valid,data=data,ready=ready)
            if ir and valid:i+=1
            elif ir:ib+=1
        cycles+=1;assert cycles<8000
    assert i==len(src) and not any(s.mem) and (not h or h.state=='IDLE')
    return out,s.error,cycles,ib,ob

def drive_codec(src,dec,quant,d,stall=True):
    c=Codec();c.tick(start=True,dec=dec,quant=quant,d=d);i=cycles=ib=ob=0;out=[]
    while not c.done:
        ir,ov,v=c.signals();ready=not stall or rng.randrange(5)!=0;valid=i<len(src) and (not stall or rng.randrange(5)!=0)
        if ov and ready:out.append(v)
        elif ov:ob+=1
        c.tick(valid=valid,data=src[i] if i<len(src) else 0,ready=ready)
        if ir and valid:i+=1
        elif ir:ib+=1
        cycles+=1;assert cycles<4000
    assert i==len(src) and cycles==256+32*d+ib+ob
    return out,c.error,ib,ob

def write_vectors(path,rows):
    with vector_file(path) as f:
        f.write(f'{len(rows)}\n')
        for header,src,out in rows:
            for line in (header,src,out):f.write(' '.join(map(str,line))+'\n')

def main():
    checks=0;errors={}
    for d in range(1,12):
        maxerr=0
        for x in range(Q):
            y=compress(x,d);assert y==reciprocal(x,d)==roundhalf(Fraction(x*(1<<d),Q))%(1<<d);checks+=1
            z=decompress(y,d);maxerr=max(maxerr,min((z-x)%Q,(x-z)%Q))
        for y in range(1<<d):
            x=decompress(y,d);assert x==roundhalf(Fraction(Q*y,1<<d)) and compress(x,d)==y;checks+=1
        errors[d]=maxerr
    print('PASS quantization:',checks,'exhaustive input cases (reciprocal vs rational rounding and inverse property); max circular errors',errors)
    hist=collections.Counter()
    for b in range(256):
        src=bytes([b])*128;ref=independent_sample(src,True);assert cbd2(src)==ref;hist.update(ref[:2])
    assert [hist[x%Q] for x in range(-2,3)]==[32,128,192,128,32]
    # All 12-bit symbols, including forbidden public-key encodings.
    for base in range(0,4096,256):
        raw=list(range(base,base+256));v,bad=decode(bitpack(raw,12),12)
        assert v==[x%Q for x in raw] and bad==any(x>=Q for x in raw)
    print('PASS decode12: all 4096 raw symbols, reduction and noncanonical flag')
    print('PASS CBD2: all 256 byte values; exact histogram',dict(sorted(hist.items())))
    rows=[];ib=ob=0;times={};n=0
    pairs=lambda v:v.to_bytes(3,'little')
    directed=[bytes(840),bytes([255])*840,pairs(3328|(3329<<12))*280,pairs(3329|(3328<<12))*280,pairs(3329|(4095<<12))*152+pairs(1|(2<<12))*128,pairs(4095|(4095<<12))*153+pairs(1|(2<<12))*127,pairs(1|(4095<<12))+pairs(2|(3<<12))*279,pairs(4095|(4095<<12))*151+pairs(1|(2<<12))*127+pairs(3|(4095<<12))+pairs(4|(5<<12))]
    for seed,cbd in ((False,False),(False,True),(True,False),(True,True)):
        srcs=(directed if not seed and not cbd else [bytes([0])*(33 if seed and cbd else 34 if seed else 128),bytes([255])*(33 if seed and cbd else 34 if seed else 128)])+[randbytes(33 if seed and cbd else 34 if seed else 128 if cbd else 840) for _ in range(40)]
        for j,src in enumerate(srcs):
            data=(hashlib.shake_256(src).digest(128) if cbd else hashlib.shake_128(src).digest(840)) if seed else src
            ref=independent_sample(data,cbd);assert (seed_sample(src,cbd) if seed else cbd2(src) if cbd else rejection(src))==ref
            if seed:assert sponge('shake_256' if cbd else 'shake_128',src,len(data))==data
            out,err,t,a,b=drive_sampler(src,cbd,seed,j!=0);assert out==ref and err==(not ref);ib+=a;ob+=b;n+=1
            if j==0:times[(seed,cbd)]=t
            if j<12:rows.append(([int(seed),int(cbd),len(src),len(ref),int(not ref)],src,ref))
    print(f'PASS sampling: {n} transactions including bounded exhaustion, final group, odd acceptance, SHAKE integration; {ib} input bubbles, {ob} output stalls; no-stall zero-input examples {times}')
    write_vectors(P/'tb/vectors/sampler.txt',rows)
    rows=[];ib=ob=n=0
    for d in range(1,13):
        for quant in (False,True) if d<12 else (False,):
            limit=Q if quant or d==12 else 1<<d
            for j in range(10):
                a=[0]*256 if j==0 else [limit-1]*256 if j==1 else [rng.randrange(limit) for _ in range(256)]
                packed=bitpack([compress(x,d) for x in a] if quant else a,d)
                assert encode([compress(x,d) for x in a] if quant else a,d)==packed
                ref,bad=decode(packed,d);assert not bad
                if quant:ref=[decompress(x,d) for x in ref]
                for dec,src,exp in ((False,a,list(packed)),(True,packed,ref)):
                    out,err,x,y=drive_codec(src,dec,quant,d,j!=0);assert not err and out==exp;ib+=x;ob+=y;n+=1
                    if j<3:rows.append(([int(dec),int(quant),d,len(src),len(exp),0],src,exp))
    for pos in (0,127,255):
        a=[1]*256;a[pos]=4095;src=bitpack(a,12);ref,bad=decode(src,12);assert bad
        out,err,x,y=drive_codec(src,True,False,12);assert err and out==ref;ib+=x;ob+=y;n+=1;rows.append(([1,0,12,384,256,1],src,ref))
        out,err,x,y=drive_codec(a,False,False,12);assert err and out==list(bitpack([v if v<Q else 0 for v in a],12));ib+=x;ob+=y;n+=1;rows.append(([0,0,12,256,384,1],a,out))
    for d,quant in ((1,False),(10,True)):
        a=[0]*255+[4095];out,err,x,y=drive_codec(a,False,quant,d);assert err and not any(out);ib+=x;ob+=y;n+=1;rows.append(([0,int(quant),d,256,32*d,1],a,out))
    for d,quant in ((0,False),(13,False),(12,True)):
        c=Codec();c.tick(start=True,d=d,quant=quant);assert c.done and c.error and not c.active
    print(f'PASS codec: {n} block transactions, 3 rejected commands; {ib} input bubbles, {ob} output stalls; widths 1..12, raw/quantized, noncanonical first/middle/last')
    write_vectors(P/'tb/vectors/codec.txt',rows)
    # interrupt each sampler state, then clean command recovery
    for target in ('READ','FIRST','SECOND','OUTPUT','WIPE'):
        s=Sampler();s.tick(start=True);v=255 if target=='WIPE' else 0
        for _ in range(3000):
            if s.state==target:break
            s.tick(valid=True,data=v)
        assert s.state==target;s.tick(reset=True);assert s.state=='IDLE' and not s.done
        s.tick(start=True,cbd=True)
        out=[]
        for _ in range(1000):
            ir,ov,val=s.signals()
            if ov:out.append(val)
            s.tick(valid=True,data=0,ready=True)
            if s.done:break
        assert out==[0]*256 and not s.error
    for dec in (False,True):
        c=Codec();c.tick(start=True,dec=dec,d=12)
        for _ in range(9):c.tick(valid=True,data=1,ready=True)
        c.tick(reset=True);assert not c.active and not c.done and c.buf==0
        c.tick(start=True,dec=dec,d=1);assert c.active
    print('PASS model reset: 5 sampler states with successful reuse; codec both directions')
    print('Generated 48 sampler and 146 codec HDL vectors; execution requires HDL simulator.')
if __name__=='__main__':main()
