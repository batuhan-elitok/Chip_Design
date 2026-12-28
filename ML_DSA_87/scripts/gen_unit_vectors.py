"""Generate deterministic golden hex test vectors for Phase 2 RTL unit testbenches."""

import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from model.params import Q, N, K, L, D, GAMMA1, GAMMA2, BETA, ETA
from model.keccak import shake128, shake256
from model.mod_arith import (
    solinas_mul_hw, power2round, decompose, make_hint, use_hint, center_q,
)
from model.ntt import ntt, inv_ntt, poly_pointwise, poly_add, poly_sub, poly_neg
from model.sampler import rej_ntt_poly, rej_bounded_poly, expand_mask, sample_in_ball
from model.codec import (
    simple_bit_pack, bit_pack, hint_bit_pack, w1_encode,
)

VEC_DIR = ROOT / "tb" / "vectors"
VEC_DIR.mkdir(parents=True, exist_ok=True)


def write_hex_u24(path: Path, vals):
    with path.open("w", encoding="utf-8") as f:
        for v in vals:
            f.write(f"{v & 0xFFFFFF:06x}\n")


def write_hex_u8(path: Path, data: bytes):
    with path.open("w", encoding="utf-8") as f:
        for b in data:
            f.write(f"{b:02x}\n")


def main():
    rng = random.Random(20261228)

    # 1. NTT / INTT / PW_MUL / PW_MAC / ADD / SUB / SHIFT_D / NEG
    a = [rng.randrange(Q) for _ in range(N)]
    b = [rng.randrange(Q) for _ in range(N)]
    c = [rng.randrange(Q) for _ in range(N)]
    t1_in = [rng.randrange(1024) for _ in range(N)]

    a_ntt = ntt(a)
    a_rt = inv_ntt(a_ntt)
    assert a_rt == a
    pw_mul = poly_pointwise(a, b)
    pw_mac = poly_add(c, pw_mul)
    p_add = poly_add(a, b)
    p_sub = poly_sub(a, b)
    p_shd = [(x << D) % Q for x in t1_in]
    p_neg = poly_neg(a)

    write_hex_u24(VEC_DIR / "ntt_a.hex", a)
    write_hex_u24(VEC_DIR / "ntt_b.hex", b)
    write_hex_u24(VEC_DIR / "ntt_c.hex", c)
    write_hex_u24(VEC_DIR / "ntt_t1.hex", t1_in)
    write_hex_u24(VEC_DIR / "ntt_a_fwd.hex", a_ntt)
    write_hex_u24(VEC_DIR / "ntt_pw_mul.hex", pw_mul)
    write_hex_u24(VEC_DIR / "ntt_pw_mac.hex", pw_mac)
    write_hex_u24(VEC_DIR / "ntt_add.hex", p_add)
    write_hex_u24(VEC_DIR / "ntt_sub.hex", p_sub)
    write_hex_u24(VEC_DIR / "ntt_shd.hex", p_shd)
    write_hex_u24(VEC_DIR / "ntt_neg.hex", p_neg)

    # 2. Keccak SHAKE128 / SHAKE256
    kmsg128 = bytes((i * 19 + 5) & 0xFF for i in range(200))
    kmsg256 = bytes((i * 41 + 3) & 0xFF for i in range(180))
    write_hex_u8(VEC_DIR / "keccak_in128.hex", kmsg128)
    write_hex_u8(VEC_DIR / "keccak_out128.hex", shake128(kmsg128, 256))
    write_hex_u8(VEC_DIR / "keccak_in256.hex", kmsg256)
    write_hex_u8(VEC_DIR / "keccak_out256.hex", shake256(kmsg256, 256))

    # 3. Aux: Power2Round, Decompose, MakeHint, UseHint, NormCheck
    aux_r = [rng.randrange(Q) for _ in range(N)]
    # Force critical edge values into first 12 entries
    edges = [0, 1, 4096, 4097, 261888, 261889, 523776, 8118528, 8118529, 8380415, 8380416, (Q - 1) // 2]
    for i, e in enumerate(edges):
        aux_r[i] = e
    aux_z = [((rng.randrange(-200000, 200000)) % Q) for _ in range(N)]

    p2r_r1, p2r_r0 = [], []
    dec_r1 = []
    mh_exp, uh_exp = [], []
    for r_val, z_val in zip(aux_r, aux_z):
        r1, r0 = power2round(r_val)
        p2r_r1.append(r1)
        p2r_r0.append(r0 % Q)
        dr1, _ = decompose(r_val)
        dec_r1.append(dr1)
        h = make_hint(z_val, r_val)
        mh_exp.append(h)
        uh_exp.append(use_hint(h, r_val))

    write_hex_u24(VEC_DIR / "aux_r.hex", aux_r)
    write_hex_u24(VEC_DIR / "aux_z.hex", aux_z)
    write_hex_u24(VEC_DIR / "aux_p2r_r1.hex", p2r_r1)
    write_hex_u24(VEC_DIR / "aux_p2r_r0.hex", p2r_r0)
    write_hex_u24(VEC_DIR / "aux_dec_r1.hex", dec_r1)
    write_hex_u24(VEC_DIR / "aux_mh.hex", mh_exp)
    write_hex_u24(VEC_DIR / "aux_uh.hex", uh_exp)

    # 4. Sampler: RejNTTPoly, RejBoundedPoly, ExpandMask, SampleInBall
    rho = bytes(range(32))
    rho_p = bytes((i * 7 + 1) & 0xFF for i in range(64))
    rho_pp = bytes((i * 13 + 9) & 0xFF for i in range(64))
    c_tilde = bytes((i * 29 + 3) & 0xFF for i in range(64))

    write_hex_u8(VEC_DIR / "samp_rho.hex", rho)
    write_hex_u8(VEC_DIR / "samp_rhop.hex", rho_p)
    write_hex_u8(VEC_DIR / "samp_rhopp.hex", rho_pp)
    write_hex_u8(VEC_DIR / "samp_ctilde.hex", c_tilde)
    write_hex_u24(VEC_DIR / "samp_rej_ntt.hex", rej_ntt_poly(rho, 3, 5))
    write_hex_u24(VEC_DIR / "samp_rej_eta.hex", rej_bounded_poly(rho_p, 11))
    write_hex_u24(VEC_DIR / "samp_mask.hex", expand_mask(rho_pp, 14)[0])
    write_hex_u24(VEC_DIR / "samp_ball.hex", sample_in_ball(c_tilde))

    # 5. Codec: T1, T0, ETA, W1, Z, Hint (pack + unpack)
    c_t1 = [rng.randrange(1024) for _ in range(N)]
    c_t0 = [rng.randrange(-(1 << 12) + 1, (1 << 12) + 1) % Q for _ in range(N)]
    c_eta = [rng.randrange(-ETA, ETA + 1) % Q for _ in range(N)]
    c_w1 = [rng.randrange(16) for _ in range(N)]
    c_z = [rng.randrange(-(GAMMA1 - 1), GAMMA1 + 1) % Q for _ in range(N)]

    # Build sparse hint vector with 50 total hints across 8 polys
    c_h = [[0] * N for _ in range(K)]
    for i in range(K):
        positions = sorted(rng.sample(range(N), 6))
        for pos in positions:
            c_h[i][pos] = 1

    write_hex_u24(VEC_DIR / "codec_t1_p.hex", c_t1)
    write_hex_u8(VEC_DIR / "codec_t1_b.hex", simple_bit_pack(c_t1, 1023))
    write_hex_u24(VEC_DIR / "codec_t0_p.hex", c_t0)
    write_hex_u8(VEC_DIR / "codec_t0_b.hex", bit_pack([center_q(x) for x in c_t0], 4095, 4096))
    write_hex_u24(VEC_DIR / "codec_eta_p.hex", c_eta)
    write_hex_u8(VEC_DIR / "codec_eta_b.hex", bit_pack([center_q(x) for x in c_eta], ETA, ETA))
    write_hex_u24(VEC_DIR / "codec_w1_p.hex", c_w1)
    write_hex_u8(VEC_DIR / "codec_w1_b.hex", simple_bit_pack(c_w1, 15))
    write_hex_u24(VEC_DIR / "codec_z_p.hex", c_z)
    write_hex_u8(VEC_DIR / "codec_z_b.hex", bit_pack([center_q(x) for x in c_z], GAMMA1 - 1, GAMMA1))
    write_hex_u24(VEC_DIR / "codec_h_p.hex", [v for p in c_h for v in p])
    write_hex_u8(VEC_DIR / "codec_h_b.hex", hint_bit_pack(c_h))

    print(f"Generated Phase 2 unit test vectors in {VEC_DIR}")


if __name__ == "__main__":
    main()
