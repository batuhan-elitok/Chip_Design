#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#define Q 3329u
static uint32_t bar(uint32_t x, int shift){
    uint64_t a=x,p=shift?((a<<12)+(a<<9)+(a<<8)+(a<<7)+(a<<5)+(a<<3)+(a<<2)+(a<<1)+a):a*5039u;
    if(p >= (UINT64_C(1)<<37)) abort();
    uint32_t h=p>>24, m=shift?((h<<11)+(h<<10)+(h<<8)+h):h*Q;
    if(h>=8192 || m>x) abort();
    uint32_t r=x-m;
    if(r>=2*Q) abort();
    return r>=Q?r-Q:r;
}
static uint32_t redc(uint32_t x){
    uint32_t m=(x*3327u)&65535u;
    uint32_t t=(x+m*Q)>>16;
    if(t>=8192) abort();
    return t>=Q?t-Q:t;
}
int main(void){
    uint64_t n=0;
    for(uint32_t x=0;x<(1u<<24);x++){
        if(bar(x,0)!=x%Q || bar(x,1)!=x%Q) return 1;
        n+=2;
    }
    printf("PASS full 24-bit domain: %llu Barrett/shift-add comparisons\n",(unsigned long long)n);
    n=0;
    for(uint32_t a=0;a<Q;a++)for(uint32_t b=0;b<Q;b++){
        uint32_t x=a*b, sum=a+b, sub=a>=b?a-b:a+Q-b;
        if((sum>=Q?sum-Q:sum)!=(a+b)%Q || sub!=(a+Q-b)%Q || redc(redc(x)*1353u)!=x%Q) return 2;
        n+=3;
    }
    printf("PASS canonical pair domain: %llu add/sub/Montgomery comparisons\n",(unsigned long long)n);
    n=0;
    // Exhaustive 24-bit Montgomery input, use R^-1 modulo q (169).
    uint32_t rinv=1;
    while((rinv*65536u)%Q!=1)rinv++;
    for(uint32_t x=0;x<(1u<<24);x++){
        if(redc(x)!=(uint64_t)x*rinv%Q)return 3;
        n++;
    }
    printf("PASS full 24-bit domain: %llu Montgomery REDC comparisons (R^-1=%u)\n",(unsigned long long)n,rinv);
    printf("TOTAL arithmetic comparisons: %llu\n",(unsigned long long)(n+2ull*(1u<<24)+3ull*Q*Q));
    return 0;
}
