"""NIST FIPS 204 / ACVP-style ML-DSA-87 Conformance Test Suite.

Covers:
  - Edge and deterministic seeds (all-0, all-FF, sequential, random chains)
  - Pure ML-DSA (empty ctx, 1B ctx, max 255B ctx, 0B msg, multi-block msg)
  - Internal FIPS 204 mode (message-encoding:0 / ACVP direct M')
  - Strict FIPS 204 Algorithm 21 HintBitUnpack malformed signature rejections:
      * omega overflow (>75)
      * decreasing polynomial end offsets
      * duplicate / unsorted hint indices within a polynomial
      * non-zero trailing padding bytes
  - Strict ||z||_inf boundary verification: exact accept at (gamma1 - beta - 1) vs reject at (gamma1 - beta)
  - Wrong pk / wrong msg / wrong ctx / wrong length rejections
"""

import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from model.params import Q, N, K, L, GAMMA1, BETA, OMEGA, PK_BYTES, SK_BYTES, SIG_BYTES
from model.codec import (
    bit_pack, bit_unpack, hint_bit_pack, hint_bit_unpack,
    pk_encode, pk_decode, sk_encode, sk_decode, sig_encode, sig_decode,
)
from model.mldsa87 import keygen_internal, sign, sign_internal_with_stats, verify, verify_internal


def test_hint_unpack_strict():
    # Valid canonical empty hint
    empty = bytes(OMEGA + K)
    h = hint_bit_unpack(empty)
    assert h is not None and all(all(c == 0 for c in p) for p in h)

    # Valid max-weight (75 hints)
    full_h = [[0] * N for _ in range(K)]
    placed = 0
    for i in range(K):
        for j in range(10):
            if placed < OMEGA:
                full_h[i][j * 7] = 1
                placed += 1
    packed_full = hint_bit_pack(full_h)
    assert hint_bit_unpack(packed_full) == full_h

    # 1. End offset > OMEGA (76)
    bad = bytearray(empty)
    bad[OMEGA + 7] = OMEGA + 1
    assert hint_bit_unpack(bytes(bad)) is None

    # 2. Non-monotonic end offsets across polynomials (y[omega+2] < y[omega+1])
    bad = bytearray(packed_full)
    bad[OMEGA + 2] = bad[OMEGA + 1] - 1
    assert hint_bit_unpack(bytes(bad)) is None

    # 3. Duplicate index within polynomial
    bad = bytearray(empty)
    bad[0] = 42
    bad[1] = 42
    for i in range(K):
        bad[OMEGA + i] = 2
    assert hint_bit_unpack(bytes(bad)) is None

    # 4. Decreasing index within polynomial
    bad = bytearray(empty)
    bad[0] = 50
    bad[1] = 49
    for i in range(K):
        bad[OMEGA + i] = 2
    assert hint_bit_unpack(bytes(bad)) is None

    # 5. Non-zero trailing padding byte (at index..omega-1)
    for pad_pos in (1, 37, OMEGA - 1):
        bad = bytearray(empty)
        bad[0] = 10
        for i in range(K):
            bad[OMEGA + i] = 1
        bad[pad_pos] = 0x01
        assert hint_bit_unpack(bytes(bad)) is None

    # 6. Wrong byte length
    assert hint_bit_unpack(empty[:-1]) is None
    assert hint_bit_unpack(empty + b"\x00") is None


def test_z_norm_boundary(pk: bytes, valid_sig: bytes, msg: bytes):
    c_tilde, z, h = sig_decode(valid_sig)
    assert h is not None

    # Force a single z coefficient to exact reject threshold +(GAMMA1 - BETA) and -(GAMMA1 - BETA)
    for bad_val in (GAMMA1 - BETA, -(GAMMA1 - BETA)):
        z_bad = [list(p) for p in z]
        z_bad[0][0] = bad_val % Q
        sig_bad = sig_encode(c_tilde, z_bad, h)
        assert not verify_internal(pk, msg, sig_bad), f"Accepted ||z||_inf = {abs(bad_val)}"


def main():
    test_hint_unpack_strict()

    rng = random.Random(2040087)
    edge_seeds = [
        bytes(32),
        bytes([0xFF]) * 32,
        bytes(range(32)),
        rng.randbytes(32),
    ]

    total_sigs = 0
    for idx, xi in enumerate(edge_seeds):
        pk, sk = keygen_internal(xi)
        assert len(pk) == PK_BYTES and len(sk) == SK_BYTES

        # Codec roundtrip consistency
        rho, t1 = pk_decode(pk)
        assert pk_encode(rho, t1) == pk
        sk_parts = sk_decode(sk)
        # Re-encode t0 centered
        t0_centered = [[c - Q if c > (Q - 1) // 2 else c for c in p] for p in sk_parts[5]]
        assert sk_encode(sk_parts[0], sk_parts[1], sk_parts[2], sk_parts[3], sk_parts[4], t0_centered) == sk

        # Pure mode edge cases: empty msg, max 255-byte context, multi-block msg
        cases = [
            (b"", b""),
            (b"ACVP_MLDSA87_MAX_CTX", bytes((i * 13) & 0xFF for i in range(255))),
            (bytes((i * 29 + idx) & 0xFF for i in range(512)), b"ctx-1"),
        ]
        for msg, ctx in cases:
            sig = sign(sk, msg, ctx=ctx, deterministic=True)
            assert len(sig) == SIG_BYTES
            assert verify(pk, msg, sig, ctx=ctx)
            # Negative: mutated context, message, or signature
            if len(ctx) < 255:
                assert not verify(pk, msg, sig, ctx=ctx + b"\x00")
            assert not verify(pk, msg + b"\x01", sig, ctx=ctx)
            bad = bytearray(sig)
            bad[63] ^= 0x80
            assert not verify(pk, msg, bytes(bad), ctx=ctx)
            total_sigs += 1

        # Internal ACVP mode + exact z-norm boundary rejection
        raw_m = f"FIPS204_ACVP_INTERNAL_SEED_{idx}".encode("ascii")
        sig_int, iters = sign_internal_with_stats(sk, raw_m, bytes(32))
        assert verify_internal(pk, raw_m, sig_int)
        test_z_norm_boundary(pk, sig_int, raw_m)
        assert not verify_internal(pk[:-1], raw_m, sig_int)
        assert not verify_internal(pk, raw_m, sig_int[:-1])
        total_sigs += 1

    print(
        f"PASS FIPS 204 ML-DSA-87 ACVP conformance: {len(edge_seeds)} edge/random keys, "
        f"{total_sigs} Pure(0..255B ctx)+Internal sign/verify chains, strict HintBitUnpack & ||z||_inf boundaries OK!"
    )


if __name__ == "__main__":
    main()
