"""Cycle-level model of the shared transform scheduler, not an HDL simulator."""
from ntt import Q,G,mul
from cycle_model import Core
class PolyCore:
    def __init__(self,impl=1):
        self.impl=impl;self.ntt=Core(impl);self.a=[None]*256;self.b=[None]*256;self.reset()
    def reset(self):
        self.state='LOAD';self.count=0;self.bad=False;self.done=False;self.error=False
        self.phase=0;self.idx=0;self.pair=0;self.step=0;self.ntt.reset()
    def signals(self):
        _,_,_,nv,no,ni,_,_=self.ntt.signals()
        valid=self.state=='DRAIN' and self.phase==2 and nv
        return self.state=='LOAD' and self.count<512,self.state=='LOAD' and self.count==512,self.state!='LOAD',valid,no if valid else 0,ni if valid else 0,self.done,self.error
    def tick(self,load=False,data=0,start=False,ready=False,reset=False):
        if reset:self.reset();return
        lr,sr,*_=self.signals();nl,nr,_,nv,no,ni,_,ne=self.ntt.signals()
        self.done=self.error=False;s=self.state;phase=self.phase
        feed=self.a[self.idx] if phase!=1 else self.b[self.idx]
        dr=s=='DRAIN' and (phase!=2 or ready)
        self.ntt.tick(load=s=='FEED',data=feed,start=s=='LAUNCH',inverse=phase==2,ready=dr)
        if ne and s=='DRAIN':self.reset();self.done=self.error=True;return
        if s=='LOAD':
            if lr and load:
                (self.a if self.count<256 else self.b)[self.count%256]=data;self.count+=1;self.bad|=data>=Q
            if sr and start:
                if self.bad:self.count=0;self.bad=False;self.done=self.error=True
                else:self.phase=self.idx=0;self.state='FEED'
        elif s=='FEED' and nl:
            if self.idx==255:self.state='LAUNCH'
            else:self.idx+=1
        elif s=='LAUNCH' and nr:self.state='DRAIN'
        elif s=='DRAIN' and nv and dr:
            if phase==0:self.a[ni]=no
            elif phase==1:self.b[ni]=no
            if ni==255:
                if phase==0:self.phase=1;self.idx=0;self.state='FEED'
                elif phase==1:self.pair=self.step=0;self.state='PRODUCT'
                else:self.count=0;self.bad=False;self.state='LOAD';self.done=True
        elif s=='PRODUCT':
            e=2*self.pair;o=e+1
            if self.step==0:self.p00=mul(self.a[e],self.b[e],self.impl)
            elif self.step==1:self.p11=mul(self.a[o],self.b[o],self.impl)
            elif self.step==2:self.pg=mul(self.p11,G[self.pair],self.impl)
            elif self.step==3:self.p01=mul(self.a[e],self.b[o],self.impl)
            else:
                self.a[e]=(self.p00+self.pg)%Q;self.a[o]=(self.p01+mul(self.a[o],self.b[e],self.impl))%Q
            self.step=(self.step+1)%5
            if self.step==0:
                if self.pair==127:self.phase=2;self.idx=0;self.state='FEED'
                else:self.pair+=1
