"""Canonical ML-KEM arithmetic, FIPS 203 algorithms 9–12. Research model."""
Q,N=3329,256

def bitrev7(i):
    return int(f'{i:07b}'[::-1],2)
Z=[pow(17,bitrev7(i),Q) for i in range(128)]
G=[pow(17,2*bitrev7(i)+1,Q) for i in range(128)]

def check(f):
    if len(f)!=N or any(not 0<=x<Q for x in f): raise ValueError('expected 256 canonical coefficients')

def mul(a,b,impl=1):
    x=a*b
    if impl==0: return x%Q
    if impl==3:
        def redc(x):
            t=(x+((x*3327)&65535)*Q)>>16
            return t-Q if t>=Q else t
        return redc(redc(x)*1353)
    if impl not in (1,2): raise ValueError('unknown reducer')
    rprod=x*5039 if impl==1 else sum(x<<i for i in (12,9,8,7,5,3,2,1,0))
    h=rprod>>24
    r=x-(h*Q if impl==1 else sum(h<<i for i in (11,10,8,0)))
    return r-Q if r>=Q else r

def butterfly(u,v,z,inverse=False,impl=1):
    if inverse: return (u+v)%Q,mul((v-u)%Q,z,impl)
    t=mul(v,z,impl)
    return (u+t)%Q,(u-t)%Q

def transform(f,inverse=False,impl=1):
    check(f); f=list(f); k=127 if inverse else 1
    for span in ([2,4,8,16,32,64,128] if inverse else [128,64,32,16,8,4,2]):
        for base in range(0,N,2*span):
            for j in range(base,base+span):
                f[j],f[j+span]=butterfly(f[j],f[j+span],Z[k],inverse,impl)
            k+= -1 if inverse else 1
    if inverse: f=[mul(x,3303,impl) for x in f]
    return f

def basecase(a,b,i,impl=1):
    a0,a1=a; b0,b1=b
    return ((mul(a0,b0,impl)+mul(mul(a1,b1,impl),G[i],impl))%Q,
            (mul(a0,b1,impl)+mul(a1,b0,impl))%Q)

def multiply_ntts(a,b,impl=1):
    check(a); check(b)
    return [x for i in range(128) for x in basecase(a[2*i:2*i+2],b[2*i:2*i+2],i,impl)]

def poly_mul(a,b,impl=1):
    return transform(multiply_ntts(transform(a,impl=impl),transform(b,impl=impl),impl),True,impl)

# Independent direct evaluation in quadratic factors, no butterfly loops.
def direct_ntt(f):
    check(f); out=[]
    for i in range(128):
        g=pow(17,2*bitrev7(i)+1,Q)
        ev=od=0
        for j in range(127,-1,-1):
            ev=(ev*g+f[2*j])%Q; od=(od*g+f[2*j+1])%Q
        out.extend([ev,od])
    return out

def schoolbook(a,b):
    check(a);check(b); c=[0]*N
    for i,x in enumerate(a):
        for j,y in enumerate(b):
            k=i+j
            if k<N:c[k]+=x*y
            else:c[k-N]-=x*y
    return [x%Q for x in c]
