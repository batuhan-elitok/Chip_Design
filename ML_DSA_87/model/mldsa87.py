"""NIST FIPS 204 ML-DSA-87 Golden Reference Model (Pure + Internal KeyGen, Sign, Verify)."""

import os
from typing import List, Optional, Tuple
from .params import (
    Q, N, K, L, D, GAMMA1, GAMMA2, BETA, OMEGA,
    C_TILDE_BYTES, PK_BYTES, SK_BYTES, SIG_BYTES,
)
from .keccak import shake256
from .mod_arith import (
    power2round, decompose, high_bits, low_bits, make_hint, use_hint, inf_norm_coeff,
)
from .ntt import (
    ntt, inv_ntt, poly_add, poly_sub, poly_neg, poly_pointwise,
    vec_ntt, vec_inv_ntt, mat_vec_mul_ntt,
)
from .sampler import expand_a, expand_s, expand_mask, sample_in_ball
from .codec import pk_encode, pk_decode, sk_encode, sk_decode, sig_encode, sig_decode, w1_encode


def _vec_inf_norm(v: List[List[int]]) -> int:
    return max(inf_norm_coeff(c) for p in v for c in p)


def _format_pure_message(msg: bytes, ctx: bytes = b"") -> bytes:
    """FIPS 204 Section 5.2 / 5.3 domain prefix for Pure ML-DSA: 0x00 || len(ctx) || ctx || M."""
    if len(ctx) > 255:
        raise ValueError("Context string exceeds 255 bytes")
    return b"\x00" + bytes([len(ctx)]) + ctx + msg


def keygen_internal(xi: bytes) -> Tuple[bytes, bytes]:
    """FIPS 204 Algorithm 6: ML-DSA.KeyGen_internal(xi) -> (pk, sk)."""
    if len(xi) != 32:
        raise ValueError("Seed xi must be 32 bytes")
    expanded = shake256(xi + bytes([K, L]), 128)
    rho = expanded[0:32]
    rho_prime = expanded[32:96]
    K_key = expanded[96:128]

    A_hat = expand_a(rho)
    s1, s2 = expand_s(rho_prime)
    s1_hat = vec_ntt(s1)
    As1 = vec_inv_ntt(mat_vec_mul_ntt(A_hat, s1_hat))
    t = [poly_add(As1[i], s2[i]) for i in range(K)]

    t1 = []
    t0 = []
    for i in range(K):
        p1, p0 = [], []
        for coeff in t[i]:
            r1, r0 = power2round(coeff)
            p1.append(r1)
            p0.append(r0)
        t1.append(p1)
        t0.append(p0)

    pk = pk_encode(rho, t1)
    tr = shake256(pk, 64)
    sk = sk_encode(rho, K_key, tr, s1, s2, t0)
    assert len(pk) == PK_BYTES and len(sk) == SK_BYTES
    return pk, sk


def keygen(xi: Optional[bytes] = None) -> Tuple[bytes, bytes]:
    """FIPS 204 Algorithm 1: ML-DSA.KeyGen()."""
    if xi is None:
        xi = os.urandom(32)
    return keygen_internal(xi)


def sign_internal_with_stats(sk: bytes, M_prime: bytes, rnd: bytes) -> Tuple[bytes, int]:
    """FIPS 204 Algorithm 7: ML-DSA.Sign_internal(sk, M', rnd) -> (sig, iterations)."""
    if len(sk) != SK_BYTES:
        raise ValueError("Invalid sk length")
    if len(rnd) != 32:
        raise ValueError("rnd must be 32 bytes")

    rho, K_key, tr, s1, s2, t0 = sk_decode(sk)
    s1_hat = vec_ntt(s1)
    s2_hat = vec_ntt(s2)
    t0_hat = vec_ntt(t0)
    A_hat = expand_a(rho)

    mu = shake256(tr + M_prime, 64)
    rho_pp = shake256(K_key + rnd + mu, 64)

    kappa = 0
    iters = 0
    while True:
        iters += 1
        y = expand_mask(rho_pp, kappa)
        kappa += L
        y_hat = vec_ntt(y)
        w = vec_inv_ntt(mat_vec_mul_ntt(A_hat, y_hat))
        w1 = [[high_bits(c) for c in poly] for poly in w]

        c_tilde = shake256(mu + w1_encode(w1), C_TILDE_BYTES)
        c = sample_in_ball(c_tilde)
        c_hat = ntt(c)

        cs1 = [inv_ntt(poly_pointwise(c_hat, s1_hat[j])) for j in range(L)]
        z = [poly_add(y[j], cs1[j]) for j in range(L)]
        if _vec_inf_norm(z) >= GAMMA1 - BETA:
            continue

        cs2 = [inv_ntt(poly_pointwise(c_hat, s2_hat[i])) for i in range(K)]
        w_minus_cs2 = [poly_sub(w[i], cs2[i]) for i in range(K)]
        r0 = [[low_bits(c_val) % Q for c_val in poly] for poly in w_minus_cs2]
        if _vec_inf_norm(r0) >= GAMMA2 - BETA:
            continue

        ct0 = [inv_ntt(poly_pointwise(c_hat, t0_hat[i])) for i in range(K)]
        if _vec_inf_norm(ct0) >= GAMMA2:
            continue

        neg_ct0 = [poly_neg(p) for p in ct0]
        w_cs2_ct0 = [poly_add(w_minus_cs2[i], ct0[i]) for i in range(K)]
        h = [
            [make_hint(neg_ct0[i][j], w_cs2_ct0[i][j]) for j in range(N)]
            for i in range(K)
        ]
        hint_weight = sum(sum(p) for p in h)
        if hint_weight > OMEGA:
            continue

        sig = sig_encode(c_tilde, z, h)
        assert len(sig) == SIG_BYTES
        return sig, iters


def sign_internal(sk: bytes, M_prime: bytes, rnd: bytes) -> bytes:
    sig, _ = sign_internal_with_stats(sk, M_prime, rnd)
    return sig


def sign(
    sk: bytes,
    msg: bytes,
    ctx: bytes = b"",
    deterministic: bool = True,
    rnd: Optional[bytes] = None,
) -> bytes:
    """FIPS 204 Algorithm 2: Pure ML-DSA.Sign(sk, M, ctx)."""
    if rnd is None:
        rnd = (b"\x00" * 32) if deterministic else os.urandom(32)
    return sign_internal(sk, _format_pure_message(msg, ctx), rnd)


def verify_internal(pk: bytes, M_prime: bytes, sig: bytes) -> bool:
    """FIPS 204 Algorithm 8: ML-DSA.Verify_internal(pk, M', sig) -> bool."""
    if len(pk) != PK_BYTES or len(sig) != SIG_BYTES:
        return False
    rho, t1 = pk_decode(pk)
    c_tilde, z, h = sig_decode(sig)
    if h is None:
        return False
    if _vec_inf_norm(z) >= GAMMA1 - BETA:
        return False

    A_hat = expand_a(rho)
    tr = shake256(pk, 64)
    mu = shake256(tr + M_prime, 64)
    c = sample_in_ball(c_tilde)
    c_hat = ntt(c)
    z_hat = vec_ntt(z)

    Az = mat_vec_mul_ntt(A_hat, z_hat)
    t1_shifted = [[(coeff << D) % Q for coeff in poly] for poly in t1]
    t1_hat = vec_ntt(t1_shifted)
    ct1_hat = [poly_pointwise(c_hat, t1_hat[i]) for i in range(K)]
    w_approx = [inv_ntt(poly_sub(Az[i], ct1_hat[i])) for i in range(K)]

    w1_prime = [
        [use_hint(h[i][j], w_approx[i][j]) for j in range(N)]
        for i in range(K)
    ]
    c_tilde_prime = shake256(mu + w1_encode(w1_prime), C_TILDE_BYTES)
    return c_tilde_prime == c_tilde


def verify(pk: bytes, msg: bytes, sig: bytes, ctx: bytes = b"") -> bool:
    """FIPS 204 Algorithm 3: Pure ML-DSA.Verify(pk, M, sig, ctx)."""
    return verify_internal(pk, _format_pure_message(msg, ctx), sig)
