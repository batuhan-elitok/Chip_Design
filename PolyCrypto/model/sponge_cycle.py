"""Byte-stream transaction model of sponge RTL schedule; independent hashlib oracle in tests."""
from keccak import MODES,round_f
class Sponge:
    def __init__(self):self.reset()
    def reset(self):self.state='IDLE';self.s=bytearray(200);self.pos=0;self.done=False
    def signals(self):
        return self.state=='IDLE',self.state=='ABSORB',self.state=='SQUEEZE',self.s[self.pos] if self.state=='SQUEEZE' else 0,self.done
    def tick(self,start=False,mode='sha3_256',msg_len=0,xof_len=0,valid=False,data=0,ready=False,reset=False):
        if reset:self.reset();return
        self.done=False
        if self.state=='IDLE' and start:
            self.rate,self.suffix,fixed=MODES[mode];self.li=msg_len;self.lo=fixed if fixed is not None else xof_len
            self.s=bytearray(200);self.pos=0;self.state='ABSORB' if self.li else 'PAD'
        elif self.state=='ABSORB' and valid:
            self.s[self.pos]^=data;self.li-=1;self.pos+=1
            if self.pos==self.rate:self.perm('ABSORB' if self.li else 'PAD')
            elif not self.li:self.state='PAD'
        elif self.state=='PAD':
            self.s[self.pos]^=self.suffix;self.s[self.rate-1]^=128;self.perm('SQUEEZE')
        elif self.state=='PERM':
            a=[int.from_bytes(self.s[i:i+8],'little') for i in range(0,200,8)]
            self.s=bytearray().join(x.to_bytes(8,'little') for x in round_f(a,self.r));self.r+=1
            if self.r==24:
                self.state=self.resume
                if self.state=='SQUEEZE' and not self.lo:self.reset();self.done=True
        elif self.state=='SQUEEZE' and ready:
            self.lo-=1;self.pos+=1
            if not self.lo:self.reset();self.done=True
            elif self.pos==self.rate:self.perm('SQUEEZE')
    def perm(self,resume):self.pos=0;self.r=0;self.resume=resume;self.state='PERM'
