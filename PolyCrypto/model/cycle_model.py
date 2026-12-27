"""Independent executable transaction/FSM model, NOT an HDL simulator."""
from ntt import Q,Z,butterfly,mul
class Core:
    def __init__(self,impl=1): self.impl=impl; self.mem=[None]*256; self.reset()
    def reset(self):
        self.state='LOAD'; self.loaded=0; self.bad=False; self.done=False; self.error=False
        self.idx=0; self.k=0; self.span=0; self.base=0; self.j=0; self.inv=False
    def signals(self):
        valid=self.state=='OUT_WAIT'
        return (self.state=='LOAD' and self.loaded<256,self.state=='LOAD' and self.loaded==256,
                self.state!='LOAD',valid,self.drain if valid else 0,self.idx if valid else 0,self.done,self.error)
    def tick(self,load=False,data=0,start=False,inverse=False,ready=False,reset=False):
        if reset: self.reset();return
        lr,sr,*_=self.signals(); self.done=self.error=False
        s=self.state
        if s=='LOAD':
            if lr and load:
                self.mem[self.loaded]=data if data<Q else 0; self.loaded+=1; self.bad|=data>=Q
            if sr and start:
                if self.bad: self.loaded=0;self.bad=False;self.done=self.error=True
                else:
                    self.inv=inverse;self.span=2 if inverse else 128;self.k=127 if inverse else 1
                    self.j=self.base=self.idx=0;self.state='RD'
        elif s=='RD': self.u=self.mem[self.j];self.v=self.mem[self.j+self.span];self.state='EX'
        elif s=='EX': self.w0,self.w1=butterfly(self.u,self.v,Z[self.k],self.inv,self.impl);self.state='WR'
        elif s=='WR':
            self.mem[self.j]=self.w0;self.mem[self.j+self.span]=self.w1
            if self.j+1<self.base+self.span:self.j+=1;self.state='RD'
            else:
                self.k=(self.k+(-1 if self.inv else 1))%128
                if self.base+2*self.span<256:self.base+=2*self.span;self.j=self.base;self.state='RD'
                elif self.span==(128 if self.inv else 2):self.idx=0;self.state='SCALE_RD' if self.inv else 'OUT_RD'
                else:self.span=self.span*2 if self.inv else self.span//2;self.base=self.j=0;self.state='RD'
        elif s=='SCALE_RD':self.v=self.mem[self.idx];self.state='SCALE_EX'
        elif s=='SCALE_EX':self.w0=mul(self.v,3303,self.impl);self.state='SCALE_WR'
        elif s=='SCALE_WR':
            self.mem[self.idx]=self.w0
            if self.idx==255:self.idx=0;self.state='OUT_RD'
            else:self.idx+=1;self.state='SCALE_RD'
        elif s=='OUT_RD':self.drain=self.mem[self.idx];self.state='OUT_WAIT'
        elif s=='OUT_WAIT' and ready:
            if self.idx==255:self.loaded=0;self.bad=False;self.done=True;self.state='LOAD'
            else:self.idx+=1;self.state='OUT_RD'
