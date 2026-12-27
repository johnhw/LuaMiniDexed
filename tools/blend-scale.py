#!/usr/bin/env python3
#
# Prints the blend waves' scale table (BlendScale in
# src/cores/dexed/patches/synth-dexed-waves.diff: 1 / the peak of the sine plus its
# harmonics, for each amount 0..99 of the even, odd and rich blends), as C
# rows to paste there. Run it after changing a blend's shape.
#
# Usage: tools/blend-scale.py
#
import math
N=200000
def peak(f):
    best=0;bi=0
    for i in range(N):
        v=abs(f(2*math.pi*i/N))
        if v>best: best,bi=v,i
    # refine by golden search around bi
    lo,hi=2*math.pi*(bi-1)/N,2*math.pi*(bi+1)/N
    for _ in range(60):
        m1=lo+(hi-lo)/3; m2=hi-(hi-lo)/3
        if abs(f(m1))<abs(f(m2)): lo=m1
        else: hi=m2
    return max(best,abs(f((lo+hi)/2)))
waves={
 'even':lambda a:(lambda p:math.sin(p)+a*math.sin(2*p)),
 'odd':lambda a:(lambda p:math.sin(p)+a*math.sin(3*p)),
 'rich':lambda a:(lambda p:math.sin(p)+a*math.sin(2*p)+a*a*math.sin(3*p)),
}
out=[]
for name,w in waves.items():
    vals=[1/peak(w(k/99)) for k in range(100)]
    out.append("  // %s"%name)
    for i in range(0,100,8):
        out.append("  "+", ".join("%.7ff"%v for v in vals[i:i+8])+",")
print("\n".join(out))
