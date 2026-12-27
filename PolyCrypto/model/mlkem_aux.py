"""ML-KEM auxiliary math (FIPS 203 section 4.2). Research only."""
import hashlib
Q=3329
N=256

def compress(x,d):
    if not 1<=d<12 or not 0<=x<Q: raise ValueError('range')
    return ((x*(1<<d)+Q//2)//Q)&((1<<d)-1)

def decompress(y,d):
    if not 1<=d<12 or not 0<=y<1<<d: raise ValueError('range')
    return (Q*y+(1<<(d-1)))>>d

def encode(a,d):
    if not 1<=d<=12 or len(a)!=N or any(not 0<=x<(Q if d==12 else 1<<d) for x in a): raise ValueError('range')
    return sum(x<<(i*d) for i,x in enumerate(a)).to_bytes(32*d,'little')

def decode(data,d):
    if not 1<=d<=12 or len(data)!=32*d: raise ValueError('length')
    value=int.from_bytes(data,'little'); mask=(1<<d)-1
    raw=[(value>>(i*d))&mask for i in range(N)]
    return ([x%Q for x in raw],any(x>=Q for x in raw)) if d==12 else (raw,False)

def rejection(data):
    if len(data)!=840: raise ValueError('budget')
    out=[]
    for i in range(0,len(data),3):
        a,b,c=data[i:i+3]
        out.extend(x for x in (a+256*(b&15),(b>>4)+16*c) if x<Q)
        if len(out)>=N:return out[:N]
    return [] # uniform failure, no partial output

def cbd2(data):
    if len(data)!=128: raise ValueError('length')
    return [(bin(n&3).count("1")-bin((n>>2)&3).count("1"))%Q for x in data for n in (x&15,x>>4)]

def seed_sample(seed,cbd=False):
    if len(seed)!=(33 if cbd else 34):raise ValueError('length')
    return cbd2(hashlib.shake_256(seed).digest(128)) if cbd else rejection(hashlib.shake_128(seed).digest(840))
