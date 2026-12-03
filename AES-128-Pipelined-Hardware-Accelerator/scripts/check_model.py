#!/usr/bin/env python3
"""Source-derived mathematical and cycle-model checks; NOT an HDL simulator."""
from pathlib import Path
from collections import deque
from functools import lru_cache
from random import Random
import re

ROOT = Path(__file__).resolve().parents[1]
RTL = ROOT / 'rtl'
rom = dict((int(a,16),int(b,16)) for a,b in re.findall(r"rom\[8'h([0-9a-f]{2})\]\s*=\s*8'h([0-9a-f]{2})", (RTL/'sbox_bram.v').read_text(),re.I))
assert len(rom)==256 and len(set(rom.values()))==256
shift = [(127-int(a))//8 for a in re.findall(r'subbytes_out\[(\d+):\d+\]',(RTL/'aes_round.v').read_text())]
assert sorted(shift)==list(range(16))
rcon = [int(x,16) for x in re.findall(r"\.rcon\(8'h([0-9a-f]+)\)",(RTL/'aes_key_expand.v').read_text(),re.I)]
assert len(rcon)==10
vectors = []
for n,k,p,c in re.findall(r"(\d+): vector_at = 384'h([0-9a-f]+)_([0-9a-f]+)_([0-9a-f]+);",(ROOT/'tb/aes_axi_tb.sv').read_text()):
    assert int(n)==len(vectors)
    vectors.append(tuple(bytes.fromhex(x) for x in (k,p,c)))
assert len(vectors)==393

def xor(a,b): return bytes(x^y for x,y in zip(a,b))
def xtime(x): return ((x<<1)&255) ^ (0x1b if x&128 else 0)
def sub(x): return bytes(rom[b] for b in x)
def key_step(k,rc):
    a,b,c,d=(k[i:i+4] for i in range(0,16,4))
    w=xor(a,xor(sub(d[1:]+d[:1]),bytes([rc,0,0,0])))
    x=xor(b,w); y=xor(c,x); z=xor(d,y)
    return w+x+y+z
@lru_cache(maxsize=2048)
def keys(k):
    result=[k]
    for rc in rcon: result.append(key_step(result[-1],rc))
    return result

def mix(x):
    out=[]
    for i in range(0,16,4):
        a,b,c,d=x[i:i+4]
        out += [xtime(a)^xtime(b)^b^c^d, a^xtime(b)^xtime(c)^c^d,
                a^b^xtime(c)^xtime(d)^d, xtime(a)^a^b^c^xtime(d)]
    return bytes(out)
def round_fn(state,k,last):
    x=sub(state); x=bytes(x[i] for i in shift)
    return xor(x if last else mix(x),k)
@lru_cache(maxsize=8192)
def encrypt(k,p):
    rk=keys(k); p=xor(p,rk[0])
    for i in range(1,11): p=round_fn(p,rk[i],i==10)
    return p

# Independent AES algebra: regenerate every S-box byte without a lookup table.
def gf_mul(a,b):
    r=0
    while b:
        if b&1:r^=a
        a=xtime(a); b>>=1
    return r
def algebra_sbox(a):
    inv=0 if a==0 else next(b for b in range(1,256) if gf_mul(a,b)==1)
    def rot(x,n):return ((x<<n)|(x>>(8-n)))&255
    return inv^rot(inv,1)^rot(inv,2)^rot(inv,3)^rot(inv,4)^0x63
for i in range(256): assert rom[i]==algebra_sbox(i)
for k,p,c in vectors: assert encrypt(k,p)==c
print('PASS AES mathematics: all 256 ROM entries + 393 independent known/random ciphertexts')

# Verify the two-cycle-per-round key schedule settles within the warmup limit.
z=bytes(16); rk=keys(z); schedule=list(rk); delayed=list(rk[:-1]); k=vectors[7][0]
for cycle in range(1,23):
    schedule,delayed=[k]+[key_step(d,rc) for d,rc in zip(delayed,rcon)],schedule[:-1]
    if cycle>=21: assert schedule==keys(k)
print('PASS key schedule model: 21 edge settling; 22-cycle guard is sufficient')

class Model:
    """Cycle model of wrapper credit, FIFO, skid and delayed AES pipeline.
    Encodes RTL equations explicitly; no Verilog elaboration or event kernel.
    """
    def __init__(self, legacy=False):
        self.legacy=legacy; self.total_in=self.total_out=self.discard=0
        self.peak=0; self.tick_no=0; self.longest=0; self.run=0; self.stalls=0
        self.reset()
    def reset(self):
        self.discard+=len(getattr(self,'expected',()))
        self.lock=self.latched=z; self.warm=0; self.pipe=[None]*20
        self.fifo=[None]*32; self.rd=self.wr=self.count=0; self.dout=None
        self.expected=deque(); self.held=None; self.run=0
    @property
    def occupied(self): return sum(x is not None for x in self.pipe)+self.count+(self.dout is not None)
    def ready(self,key):
        kr=self.warm>=22 and (self.legacy or self.lock==self.latched)
        return kr and (self.legacy or key==self.lock) and self.occupied<32
    def tick(self,key,pt=None,out_ready=True):
        self.tick_no+=1; occupied=self.occupied; assert occupied==len(self.expected)<=32
        if self.held is not None: assert self.dout==self.held
        self.held=self.dout if not out_ready else None
        ready=self.ready(key); accept=pt is not None and ready
        if pt is not None and not ready:self.stalls+=1
        if accept:
            assert key==self.lock and self.lock==self.latched, 'wrong-key acceptance'
            self.expected.append((encrypt(key,pt),self.tick_no)); self.total_in+=1; self.run+=1
            self.longest=max(self.longest,self.run)
        else:self.run=0
        pop=self.dout is not None and out_ready
        if pop:
            c,t=self.expected.popleft(); assert self.dout==c; self.total_out+=1
            assert self.tick_no-t>=22
        read=self.count>0 and (self.dout is None or out_ready)
        push=self.pipe[-1]
        if read:
            self.dout=self.fifo[self.rd]; self.rd=(self.rd+1)%32
        elif pop:self.dout=None
        if push is not None:
            assert self.count<32
            self.fifo[self.wr]=push; self.wr=(self.wr+1)%32
        self.count+=int(push is not None)-int(read)
        self.pipe=[encrypt(self.lock,pt) if accept else None]+self.pipe[:-1]
        new_lock=self.lock
        if occupied==0 and key!=self.lock and (not self.legacy or self.warm>=22):new_lock=key
        if self.lock!=self.latched:self.latched=self.lock;self.warm=0
        else:self.warm=min(31,self.warm+1)
        self.lock=new_lock
        self.peak=max(self.peak,self.occupied)
        assert self.occupied==len(self.expected)<=32 and 0<=self.count<=32
        return accept, pop

# Reproduce the old readiness race in the abstract model.
m=Model(legacy=True)
for _ in range(30):m.tick(z)
try:m.tick(vectors[0][0],vectors[0][1])
except AssertionError as exc:assert str(exc)=='wrong-key acceptance'
else:raise AssertionError('Legacy race not reproduced')
print('PASS legacy immediate-rekey race reproduced in model')

m=Model(); k=vectors[0][0]; p=vectors[0][1]
def send(m,k,p,out=True):
    for _ in range(2000):
        if m.tick(k,p,out)[0]:return
    raise AssertionError('timeout')
def drain(m,k):
    for _ in range(1000):
        if not m.occupied and m.ready(k):return
        m.tick(k)
    raise AssertionError('drain timeout')
for key,p,_ in vectors[:9]:send(m,key,p)
drain(m,vectors[8][0]); drain(m,k)
# Full rate and exact observed unstalled handshake latency.
start=m.tick_no
for key,p,_ in vectors[9:137]:assert m.tick(key,p)[0]
while m.occupied:m.tick(k)
assert m.longest>=128 and m.tick_no-start==128+22
for key,p,_ in vectors[9:41]:assert m.tick(key,p,False)[0]
for _ in range(48):m.tick(k,out_ready=False)
assert m.occupied==32 and not m.ready(k)
rng=Random(0xA35C)
for key,p,_ in vectors[41:137]:
    while not m.tick(key,p,rng.randrange(3)==0)[0]:pass
drain(m,k)
# Change key before old result can be consumed; hold input stable.
send(m,k,p,False); k2,p2,_=vectors[137]
for _ in range(80):assert not m.tick(k2,p2,False)[0]
send(m,k2,p2);drain(m,k2)
m.tick(bytes([1])*16);m.tick(bytes([2])*16);send(m,k,vectors[0][1]);drain(m,k)
for key,p,_ in vectors[137:]:send(m,key,p)
drain(m,k)
for key,p,_ in vectors[9:21]:assert m.tick(key,p,False)[0]
for _ in range(25):m.tick(k,out_ready=False)
m.reset();send(m,*vectors[7][:2]);drain(m,vectors[7][0])
assert (m.total_in,m.total_out,m.discard,m.peak)==(537,525,12,32)
print(f'PASS directed cycle model: accepted={m.total_in}, checked={m.total_out}, discarded={m.discard}, peak={m.peak}, longest burst={m.longest}')

# Additional randomized cycles: legal held input, bursts of output stalls,
# rekeys while occupied, rapid idle key changes and reset interruptions.
m=Model(); rng=Random(20261203); key=z; pending=None
for i in range(100000):
    if rng.randrange(997)==0:
        m.reset(); pending=None; key=z
    if pending is None and rng.randrange(10)<7:
        if rng.randrange(64)==0:key=rng.randbytes(16)
        pending=rng.randbytes(16)
    elif pending is None and rng.randrange(50)==0:key=rng.randbytes(16)
    out=(i%179>=70) and rng.randrange(5)!=0
    if m.tick(key,pending,out)[0]:pending=None
if pending is not None:send(m,key,pending)
drain(m,key)
assert m.total_in==m.total_out+m.discard and m.peak==32
print(f'PASS 100,000 randomized cycles: accepted={m.total_in}, checked={m.total_out}, reset-discarded={m.discard}, peak={m.peak}, stall cycles={m.stalls}')

class WordModel:
    """Abstract 32-bit adapter using the same wrapper model."""
    def __init__(self):
        self.core=Model(); self.reset()
    def reset(self):
        self.core.reset(); self.key=z; self.in_words=[]; self.is_key=False
        self.pending=None; self.out_words=deque(); self.was_held=None
    def tick(self,word=None,is_key=False,out_ready=False):
        ready=self.pending is None and (not self.in_words or is_key==self.is_key)
        accept=word is not None and ready
        old_dout=self.core.dout
        assert self.was_held is None or (self.out_words and self.out_words[0]==self.was_held)
        self.was_held=self.out_words[0] if self.out_words and not out_ready else None
        core_accept, core_pop=self.core.tick(self.key,self.pending,not self.out_words)
        received=self.out_words.popleft() if self.out_words and out_ready else None
        if core_pop:
            assert not self.out_words
            self.out_words.extend(old_dout[i:i+4] for i in range(0,16,4))
        if core_accept:self.pending=None
        if accept:
            if not self.in_words:self.is_key=is_key
            self.in_words.append(word)
            if len(self.in_words)==4:
                frame=b''.join(self.in_words); self.in_words=[]
                if self.is_key:self.key=frame
                else:self.pending=frame
        return accept,received
    def frame(self,block,is_key):
        for i in range(0,16,4):
            for _ in range(1000):
                if self.tick(block[i:i+4],is_key)[0]:break
            else:raise AssertionError('adapter input timeout')
    def receive(self,expected):
        for i in range(0,16,4):
            for _ in range(5):self.tick()
            for _ in range(1000):
                _,word=self.tick(out_ready=True)
                if word is not None:
                    assert word==expected[i:i+4];break
            else:raise AssertionError('adapter output timeout')

w=WordModel()
for index in (0,7):
    key,p,c=vectors[index]; w.frame(key,True);w.frame(p,False)
for index in (0,7):w.receive(vectors[index][2])
assert w.tick(bytes.fromhex('deadbeef'),True)[0]
assert w.tick(bytes.fromhex('12345678'),True)[0]
assert not w.tick(bytes(4),False)[0] # malformed mid-frame tag is blocked
w.reset();w.frame(z,False);w.receive(vectors[5][2]);assert not w.in_words and w.pending is None and not w.out_words
print('PASS narrow adapter model: 3 ciphertext blocks / 12 words, stalls, rekey, partial-frame reset, invalid tag blocked')

print('NOTE: source-derived mathematical and control models only; not RTL simulation/synthesis.')
