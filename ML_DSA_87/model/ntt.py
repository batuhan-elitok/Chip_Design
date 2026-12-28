"""FIPS 204 Algorithms 41 & 42: 256-point NTT, Inverse NTT, and polynomial vector ops."""

from typing import List
from .params import Q, N, ZETA, N_INV
from .mod_arith import mod_add, mod_sub, solinas_mul_hw


def _brv8(x: int) -> int:
    r = 0
    for _ in range(8):
        r = (r << 1) | (x & 1)
        x >>= 1
    return r


ZETAS: List[int] = [pow(ZETA, _brv8(k), Q) for k in range(N)]


def ntt(a: List[int]) -> List[int]:
    """FIPS 204 Algorithm 41: Forward NTT (Cooley-Tukey)."""
    w = [x % Q for x in a]
    m = 0
    length = 128
    while length >= 1:
        for start in range(0, N, 2 * length):
            m += 1
            z = ZETAS[m]
            for j in range(start, start + length):
                t = solinas_mul_hw(z, w[j + length])
                w[j + length] = mod_sub(w[j], t)
                w[j] = mod_add(w[j], t)
        length >>= 1
    return w


def inv_ntt(a: List[int]) -> List[int]:
    """FIPS 204 Algorithm 42: Inverse NTT (Gentleman-Sande + N^-1 scaling)."""
    w = [x % Q for x in a]
    m = 256
    length = 1
    while length < N:
        for start in range(0, N, 2 * length):
            m -= 1
            z = Q - ZETAS[m]  # -zeta^{brv(m)} mod q (ZETAS[m] != 0)
            for j in range(start, start + length):
                t = w[j]
                w[j] = mod_add(t, w[j + length])
                diff = mod_sub(t, w[j + length])
                w[j + length] = solinas_mul_hw(z, diff)
        length <<= 1
    return [solinas_mul_hw(x, N_INV) for x in w]


def poly_add(a: List[int], b: List[int]) -> List[int]:
    return [mod_add(x % Q, y % Q) for x, y in zip(a, b)]


def poly_sub(a: List[int], b: List[int]) -> List[int]:
    return [mod_sub(x % Q, y % Q) for x, y in zip(a, b)]


def poly_neg(a: List[int]) -> List[int]:
    return [0 if (x % Q) == 0 else Q - (x % Q) for x in a]


def poly_pointwise(a_hat: List[int], b_hat: List[int]) -> List[int]:
    return [solinas_mul_hw(x % Q, y % Q) for x, y in zip(a_hat, b_hat)]


def vec_ntt(v: List[List[int]]) -> List[List[int]]:
    return [ntt(p) for p in v]


def vec_inv_ntt(v: List[List[int]]) -> List[List[int]]:
    return [inv_ntt(p) for p in v]


def mat_vec_mul_ntt(A_hat: List[List[List[int]]], v_hat: List[List[int]]) -> List[List[int]]:
    out = []
    for row in A_hat:
        acc = [0] * N
        for a_ij, v_j in zip(row, v_hat):
            prod = poly_pointwise(a_ij, v_j)
            acc = poly_add(acc, prod)
        out.append(acc)
    return out
