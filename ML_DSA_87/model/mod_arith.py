"""23-bit modular arithmetic, Solinas multiplier hardware model, and FIPS 204 rounding/hints."""

from typing import Tuple
from .params import Q, D, GAMMA2, ALPHA


def mod_q(x: int) -> int:
    return x % Q


def mod_add(a: int, b: int) -> int:
    s = a + b
    return s - Q if s >= Q else s


def mod_sub(a: int, b: int) -> int:
    d = a - b
    return d + Q if d < 0 else d


def solinas_mul_hw(a: int, b: int) -> int:
    """Bit-exact model of 4-stage pipelined Solinas modular multiplier for q = 2^23 - 2^13 + 1.

    Stage 1-2: 23x23 -> 46-bit product P (2 DSP48E1 slices with PREG).
    Stage 3:   Solinas fold 1 using 2^23 == 2^13 - 1 (mod q).
    Stage 4:   Signed top-bit fold + canonical selection in [0, q-1].
    """
    assert 0 <= a < Q and 0 <= b < Q
    p = a * b
    p0 = p & 0x7FFFFF
    p1 = (p >> 23) & 0x3FF
    p2 = (p >> 33) & 0x3FF
    p3 = (p >> 43) & 0x7

    p123 = p1 + p2 + p3
    p23 = p2 + p3
    s = p0 + (p123 << 13) - (p23 << 10) - (p3 << 20) - p123

    # Stage 4: arithmetic split of 26-bit signed s = h * 2^23 + lo
    h = s >> 23
    lo = s & 0x7FFFFF
    t = lo + (h << 13) - h
    if t < 0:
        t += Q
    elif t >= Q:
        t -= Q
    return t


def mod_pm(r: int, alpha: int) -> int:
    """FIPS 204 centered remainder r mod^+- alpha in (-alpha/2, alpha/2]."""
    r = r % alpha
    if r > (alpha >> 1):
        r -= alpha
    return r


def center_q(r: int) -> int:
    """Map canonical [0, q-1] to centered [-(q-1)/2, (q-1)/2]."""
    r = r % Q
    if r > ((Q - 1) >> 1):
        r -= Q
    return r


def inf_norm_coeff(r: int) -> int:
    return abs(center_q(r))


def power2round(r: int) -> Tuple[int, int]:
    """FIPS 204 Algorithm 35: Power2Round(r) -> (r1, r0) with r = r1*2^13 + r0."""
    r = r % Q
    r0 = mod_pm(r, 1 << D)
    r1 = (r - r0) >> D
    return r1, r0


def power2round_hw(r: int) -> Tuple[int, int]:
    """Division-free RTL-exact Power2Round for d = 13."""
    r1 = (r + (1 << (D - 1)) - 1) >> D
    r0 = r - (r1 << D)
    return r1, r0


def decompose(r: int) -> Tuple[int, int]:
    """FIPS 204 Algorithm 36: Decompose(r) -> (r1, r0) for ML-DSA-87 (gamma2 = (q-1)/32)."""
    r_plus = r % Q
    r0 = mod_pm(r_plus, ALPHA)
    if r_plus - r0 == Q - 1:
        return 0, r0 - 1
    return (r_plus - r0) // ALPHA, r0


def decompose_hw(r: int) -> Tuple[int, int]:
    """Zero-DSP, division-free RTL-exact Decompose for ML-DSA-87 (2*gamma2 = 2^19 - 2^9)."""
    a1 = (r + 127) >> 7
    a1 = ((a1 << 10) + a1 + (1 << 21)) >> 22
    r1 = a1 & 0xF
    r0 = r - ((r1 << 19) - (r1 << 9))
    if r0 > ((Q - 1) >> 1):
        r0 -= Q
    return r1, r0


def high_bits(r: int) -> int:
    return decompose(r)[0]


def low_bits(r: int) -> int:
    return decompose(r)[1]


def make_hint(z: int, r: int) -> int:
    """FIPS 204 Algorithm 39: MakeHint(z, r)."""
    r1 = high_bits(r)
    v1 = high_bits((r + z) % Q)
    return 1 if r1 != v1 else 0


def use_hint(h: int, r: int) -> int:
    """FIPS 204 Algorithm 40: UseHint(h, r)."""
    m = (Q - 1) // ALPHA  # 16
    r1, r0 = decompose(r)
    if h == 1:
        if r0 > 0:
            return (r1 + 1) % m
        return (r1 - 1) % m
    return r1
