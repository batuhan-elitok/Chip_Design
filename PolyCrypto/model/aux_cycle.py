"""Transaction-level schedule models; not HDL execution."""
class Sampler:
    def __init__(self):self.mem=[0]*256;self.reset()
    def reset(self):
        self.state='IDLE';self.count=0;self.i=0;self.pending=[];self.pair=[];self.done=False;self.error=False
    def tick(self,start=False,cbd=False,valid=False,data=0,ready=False,reset=False):
        if reset:self.reset();return
        self.done=self.error=False
        if self.state=='IDLE' and start:
            self.cbd=cbd;self.left=128 if cbd else 840;self.count=self.i=0;self.pair=[];self.state='READ'
        elif self.state=='READ' and valid:
            self.left-=1
            if self.count==256:
                if not self.left:self.state='OUTPUT'
            else:
                self.pair.append(data)
                if len(self.pair)==(1 if self.cbd else 3):
                    if self.cbd:
                        v=self.pair[0];self.pending=[(sum((v>>(i+j))&1 for j in (0,1))-sum((v>>(i+j))&1 for j in (2,3)))%3329 for i in (0,4)]
                    else:
                        x=int.from_bytes(bytes(self.pair),'little');self.pending=[x&4095,x>>12]
                    self.pair=[];self.state='FIRST'
        elif self.state in ('FIRST','SECOND'):
            v=self.pending.pop(0)
            if self.count<256 and v<3329:self.mem[self.count]=v;self.count+=1
            if self.state=='FIRST':self.state='SECOND'
            elif self.left:self.state='READ'
            else:self.state='OUTPUT' if self.count==256 else 'WIPE'
        elif self.state=='WIPE' or (self.state=='OUTPUT' and ready):
            self.mem[self.i]=0;self.i+=1
            if self.i==256:self.error=self.state=='WIPE';self.done=True;self.state='IDLE'
    def signals(self):return self.state=='READ',self.state=='OUTPUT',self.mem[self.i] if self.state=='OUTPUT' else 0

def reciprocal(x,d):
    v=(x<<d)+1664;t=v*5039>>24
    return (t+int(v-t*3329>=3329))&((1<<d)-1)

class Codec:
    def __init__(self):self.reset()
    def reset(self):self.active=False;self.done=self.error=False;self.buf=0;self.bits=0
    def signals(self):
        if not self.active:return False,False,0
        if self.dec:
            raw=self.buf&self.mask
            val=(raw*3329+(1<<(self.d-1)))>>self.d if self.quant else raw%3329 if self.d==12 else raw
            return self.nb<32*self.d and self.bits<self.d,self.bits>=self.d,val
        return self.nc<256 and self.bits<8,self.bits>=8,self.buf&255
    def tick(self,start=False,dec=False,quant=False,d=1,valid=False,data=0,ready=False,reset=False):
        if reset:self.reset();return
        self.done=self.error=False
        if not self.active:
            if start:
                if not 1<=d<=12 or quant and d==12:self.done=self.error=True;return
                self.active=True;self.dec=dec;self.quant=quant;self.d=d;self.mask=(1<<d)-1;self.nc=self.nb=self.buf=self.bits=0;self.bad=False
            return
        ir,ov,_=self.signals()
        if ov and ready:
            if self.dec:
                self.bad|=self.d==12 and (self.buf&self.mask)>=3329;self.buf>>=self.d;self.bits-=self.d;self.nc+=1;end=self.nc==256
            else:self.buf>>=8;self.bits-=8;self.nb+=1;end=self.nb==32*self.d
            if end:self.active=False;self.done=True;self.error=self.bad;assert self.buf==self.bits==0
        elif ir and valid:
            if self.dec:self.buf|=data<<self.bits;self.bits+=8;self.nb+=1
            else:
                bad=data>=(3329 if self.quant or self.d==12 else 1<<self.d);self.bad|=bad
                v=0 if bad else reciprocal(data,self.d) if self.quant else data
                self.buf|=v<<self.bits;self.bits+=self.d;self.nc+=1
        assert 0<=self.bits<=19
