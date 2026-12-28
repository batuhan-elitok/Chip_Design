"""FIPS 204 Algorithms 14-28: Bit packing, key encoding, and signature encoding."""

from typing import List, Optional, Tuple
from .params import Q, N, K, L, D, ETA, GAMMA1, OMEGA, C_TILDE_BYTES
from .mod_arith import center_q


def simple_bit_pack(w: List[int], b: int) -> bytes:
    """FIPS 204 Algorithm 16: pack N unsigned integers in [0, b]."""
    bits = b.bit_length()
    acc = 0
    nbits = 0
    out = bytearray()
    for val in w:
        assert 0 <= val <= b
        acc |= val << nbits
        nbits += bits
        while nbits >= 8:
            out.append(acc & 0xFF)
            acc >>= 8
            nbits -= 8
    assert nbits == 0
    return bytes(out)


def simple_bit_unpack(v: bytes, b: int) -> List[int]:
    """FIPS 204 Algorithm 18: unpack N unsigned integers of bitlen(b) bits."""
    bits = b.bit_length()
    mask = (1 << bits) - 1
    acc = 0
    nbits = 0
    pos = 0
    out = []
    for _ in range(N):
        while nbits < bits:
            acc |= v[pos] << nbits
            pos += 1
            nbits += 8
        out.append(acc & mask)
        acc >>= bits
        nbits -= bits
    return out


def bit_pack(w: List[int], a: int, b: int) -> bytes:
    """FIPS 204 Algorithm 17: pack N signed integers in [-a, b] as (b - w)."""
    return simple_bit_pack([b - x for x in w], a + b)


def bit_unpack(v: bytes, a: int, b: int) -> List[int]:
    """FIPS 204 Algorithm 19: unpack N signed integers in [-a, b]."""
    return [b - u for u in simple_bit_unpack(v, a + b)]


def hint_bit_pack(h: List[List[int]]) -> bytes:
    """FIPS 204 Algorithm 20: HintBitPack(h) -> omega + k bytes."""
    y = bytearray(OMEGA + K)
    index = 0
    for i in range(K):
        for j in range(N):
            if h[i][j] != 0:
                y[index] = j
                index += 1
        y[OMEGA + i] = index
    return bytes(y)


def hint_bit_unpack(y: bytes) -> Optional[List[List[int]]]:
    """FIPS 204 Algorithm 21: HintBitUnpack(y) with strict FIPS 204 validation."""
    if len(y) != OMEGA + K:
        return None
    h = [[0] * N for _ in range(K)]
    index = 0
    for i in range(K):
        end = y[OMEGA + i]
        if end < index or end > OMEGA:
            return None
        first = index
        while index < end:
            if index > first and y[index - 1] >= y[index]:
                return None
            h[i][y[index]] = 1
            index += 1
    for i in range(index, OMEGA):
        if y[i] != 0:
            return None
    return h


def pk_encode(rho: bytes, t1: List[List[int]]) -> bytes:
    """FIPS 204 Algorithm 22: pkEncode(rho, t1) -> 2592 bytes."""
    out = bytearray(rho)
    b = (1 << 10) - 1
    for p in t1:
        out.extend(simple_bit_pack(p, b))
    return bytes(out)


def pk_decode(pk: bytes) -> Tuple[bytes, List[List[int]]]:
    """FIPS 204 Algorithm 23: pkDecode(pk) -> (rho, t1)."""
    rho = pk[:32]
    t1 = []
    b = (1 << 10) - 1
    step = 320  # 256 * 10 / 8
    for i in range(K):
        off = 32 + i * step
        t1.append(simple_bit_unpack(pk[off:off + step], b))
    return rho, t1


def sk_encode(
    rho: bytes,
    K_key: bytes,
    tr: bytes,
    s1: List[List[int]],
    s2: List[List[int]],
    t0: List[List[int]],
) -> bytes:
    """FIPS 204 Algorithm 24: skEncode -> 4896 bytes."""
    out = bytearray()
    out.extend(rho)
    out.extend(K_key)
    out.extend(tr)
    for p in s1:
        out.extend(bit_pack([center_q(x) for x in p], ETA, ETA))
    for p in s2:
        out.extend(bit_pack([center_q(x) for x in p], ETA, ETA))
    t0_a = (1 << (D - 1)) - 1
    t0_b = 1 << (D - 1)
    for p in t0:
        out.extend(bit_pack(p, t0_a, t0_b))
    return bytes(out)


def sk_decode(sk: bytes):
    """FIPS 204 Algorithm 25: skDecode -> (rho, K, tr, s1, s2, t0) in mod Q."""
    off = 0
    rho = sk[off:off + 32]; off += 32
    K_key = sk[off:off + 32]; off += 32
    tr = sk[off:off + 64]; off += 64

    s1 = []
    for _ in range(L):
        s1.append([x % Q for x in bit_unpack(sk[off:off + 96], ETA, ETA)])
        off += 96
    s2 = []
    for _ in range(K):
        s2.append([x % Q for x in bit_unpack(sk[off:off + 96], ETA, ETA)])
        off += 96
    t0 = []
    t0_a = (1 << (D - 1)) - 1
    t0_b = 1 << (D - 1)
    for _ in range(K):
        t0.append([x % Q for x in bit_unpack(sk[off:off + 416], t0_a, t0_b)])
        off += 416
    return rho, K_key, tr, s1, s2, t0


def sig_encode(c_tilde: bytes, z: List[List[int]], h: List[List[int]]) -> bytes:
    """FIPS 204 Algorithm 26: sigEncode -> 4627 bytes."""
    out = bytearray(c_tilde)
    for p in z:
        out.extend(bit_pack([center_q(x) for x in p], GAMMA1 - 1, GAMMA1))
    out.extend(hint_bit_pack(h))
    return bytes(out)


def sig_decode(sig: bytes):
    """FIPS 204 Algorithm 27: sigDecode -> (c_tilde, z_mod_q, h_or_None)."""
    c_tilde = sig[:C_TILDE_BYTES]
    off = C_TILDE_BYTES
    z = []
    for _ in range(L):
        z.append([x % Q for x in bit_unpack(sig[off:off + 640], GAMMA1 - 1, GAMMA1)])
        off += 640
    h = hint_bit_unpack(sig[off:off + OMEGA + K])
    return c_tilde, z, h


def w1_encode(w1: List[List[int]]) -> bytes:
    """FIPS 204 Algorithm 28: w1Encode -> 1024 bytes (4 bits/coeff)."""
    out = bytearray()
    for p in w1:
        out.extend(simple_bit_pack(p, 15))
    return bytes(out)
