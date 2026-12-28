"""FIPS 204 Algorithms 29-34: SampleInBall, ExpandA, ExpandS, ExpandMask."""

from typing import List
from .params import Q, N, K, L, TAU, GAMMA1, ETA
from .keccak import ShakeSponge, shake256
from .codec import bit_unpack


def sample_in_ball(c_tilde: bytes) -> List[int]:
    """FIPS 204 Algorithm 29: SampleInBall(rho) for tau = 60."""
    sp = ShakeSponge(136, 0x1F).absorb(c_tilde)
    sign_bytes = sp.squeeze(8)
    signs = int.from_bytes(sign_bytes, "little")
    c = [0] * N
    for i in range(N - TAU, N):
        while True:
            j = sp.squeeze(1)[0]
            if j <= i:
                break
        c[i] = c[j]
        c[j] = (Q - 1) if (signs & 1) else 1
        signs >>= 1
    return c


def rej_ntt_poly(rho: bytes, s: int, r: int) -> List[int]:
    """FIPS 204 Algorithm 30: RejNTTPoly(rho || s || r) via SHAKE128."""
    sp = ShakeSponge(168, 0x1F).absorb(rho + bytes([s, r]))
    a = []
    while len(a) < N:
        b = sp.squeeze(3)
        z = b[0] | (b[1] << 8) | ((b[2] & 0x7F) << 16)
        if z < Q:
            a.append(z)
    return a


def rej_bounded_poly(rho_prime: bytes, nonce: int) -> List[int]:
    """FIPS 204 Algorithm 31: RejBoundedPoly for eta = 2 via SHAKE256."""
    assert ETA == 2
    sp = ShakeSponge(136, 0x1F).absorb(rho_prime + nonce.to_bytes(2, "little"))
    a = []
    while len(a) < N:
        byte = sp.squeeze(1)[0]
        z0 = byte & 0x0F
        z1 = byte >> 4
        if z0 < 15:
            val = 2 - (z0 % 5)
            a.append(val % Q)
        if z1 < 15 and len(a) < N:
            val = 2 - (z1 % 5)
            a.append(val % Q)
    return a


def expand_a(rho: bytes) -> List[List[List[int]]]:
    """FIPS 204 Algorithm 32: ExpandA(rho) -> K x L matrix in NTT domain."""
    return [[rej_ntt_poly(rho, s, r) for s in range(L)] for r in range(K)]


def expand_s(rho_prime: bytes):
    """FIPS 204 Algorithm 33: ExpandS(rho') -> (s1[L], s2[K])."""
    s1 = [rej_bounded_poly(rho_prime, r) for r in range(L)]
    s2 = [rej_bounded_poly(rho_prime, L + r) for r in range(K)]
    return s1, s2


def expand_mask(rho_prime_prime: bytes, kappa: int) -> List[List[int]]:
    """FIPS 204 Algorithm 34: ExpandMask(rho'', kappa) -> y[L] in mod Q."""
    c_len = 640  # 256 * 20 / 8 for gamma1 = 2^19
    y = []
    for r in range(L):
        v = shake256(rho_prime_prime + (kappa + r).to_bytes(2, "little"), c_len)
        signed_poly = bit_unpack(v, GAMMA1 - 1, GAMMA1)
        y.append([x % Q for x in signed_poly])
    return y
