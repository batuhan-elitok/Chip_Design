"""End-to-end verification of Pure Python FIPS 204 ML-DSA-87 model against OpenSSL 3.5.4."""

import argparse
import hashlib
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from model.params import Q, N, PK_BYTES, SK_BYTES, SIG_BYTES
from model.keccak import shake128, shake256
from model.mod_arith import (
    solinas_mul_hw, power2round, power2round_hw, decompose, decompose_hw,
)
from model.ntt import ntt, inv_ntt, poly_pointwise
from model.codec import hint_bit_unpack
from model.mldsa87 import keygen_internal, sign, sign_internal_with_stats, verify, verify_internal


def find_openssl() -> str:
    candidates = [
        os.environ.get("OPENSSL_BIN", ""),
        r"C:\Program Files\Git\usr\bin\openssl.exe",
        shutil.which("openssl") or "",
    ]
    for c in candidates:
        if c and Path(c).exists():
            out = subprocess.check_output([c, "version"], text=True).strip()
            m = re.search(r"OpenSSL\s+(\d+)\.(\d+)\.(\d+)", out)
            if m and (int(m.group(1)), int(m.group(2))) >= (3, 5):
                return c
    return ""


def parse_openssl_pkey_text(text: str):
    """Extract seed (32B), priv (4896B), pub (2592B) from `openssl pkey -text -noout`."""
    sections = {}
    cur = None
    for line in text.splitlines():
        s = line.strip()
        if s in ("seed:", "priv:", "pub:"):
            cur = s[:-1]
            sections[cur] = []
        elif cur and re.match(r"^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2})*:?$", s):
            for hx in s.rstrip(":").split(":"):
                sections[cur].append(int(hx, 16))
        elif s and not line.startswith(" "):
            cur = None
    return (
        bytes(sections["seed"]),
        bytes(sections["priv"]),
        bytes(sections["pub"]),
    )


def test_primitives():
    rng = random.Random(20260417)
    # 1. Keccak vs hashlib
    for msg in [b"", b"abc", os.urandom(135), os.urandom(136), os.urandom(168), os.urandom(500)]:
        assert shake128(msg, 300) == hashlib.shake_128(msg).digest(300)
        assert shake256(msg, 300) == hashlib.shake_256(msg).digest(300)

    # 2. Solinas multiplier + Power2Round + Decompose HW equivalence
    edge_vals = [0, 1, 2, 4095, 4096, 4097, 261887, 261888, 261889,
                 523775, 523776, 523777, (Q - 1) // 2, (Q + 1) // 2, Q - 2, Q - 1]
    for a in edge_vals:
        assert power2round(a) == power2round_hw(a), f"p2r mismatch at {a}"
        assert decompose(a) == decompose_hw(a), f"decompose mismatch at {a}"
        for b in edge_vals:
            assert solinas_mul_hw(a, b) == (a * b) % Q

    for _ in range(5000):
        a = rng.randrange(Q)
        b = rng.randrange(Q)
        assert solinas_mul_hw(a, b) == (a * b) % Q
        assert power2round(a) == power2round_hw(a)
        assert decompose(a) == decompose_hw(a)

    # 3. NTT / INTT and negacyclic multiplication
    a = [rng.randrange(Q) for _ in range(N)]
    b = [rng.randrange(Q) for _ in range(N)]
    assert inv_ntt(ntt(a)) == a
    prod_ntt = inv_ntt(poly_pointwise(ntt(a), ntt(b)))
    prod_ref = [0] * N
    for i in range(N):
        for j in range(N):
            idx = i + j
            if idx < N:
                prod_ref[idx] = (prod_ref[idx] + a[i] * b[j]) % Q
            else:
                prod_ref[idx - N] = (prod_ref[idx - N] - a[i] * b[j]) % Q
    assert prod_ntt == prod_ref

    # 4. HintBitUnpack strict validation
    bad_non_mono = bytearray(83)
    bad_non_mono[0] = 10
    bad_non_mono[1] = 10  # duplicate index -> must reject
    for i in range(8):
        bad_non_mono[75 + i] = 2
    assert hint_bit_unpack(bytes(bad_non_mono)) is None

    bad_nonzero_pad = bytearray(83)
    bad_nonzero_pad[0] = 5
    bad_nonzero_pad[1] = 99  # nonzero padding byte after index=1
    for i in range(8):
        bad_nonzero_pad[75 + i] = 1
    assert hint_bit_unpack(bytes(bad_nonzero_pad)) is None

    print("PASS primitives: Keccak, Solinas HW, Power2Round/Decompose HW, NTT/INTT, Hint validation")


def test_openssl_oracle(openssl_bin: str):
    ver = subprocess.check_output([openssl_bin, "version"], text=True).strip()
    print(f"OpenSSL oracle: {ver} ({openssl_bin})")

    messages = [
        ("one_byte", b"\x42", b""),
        ("short_cnsa2", b"CNSA 2.0 ML-DSA-87 hardware verification vector", b""),
        ("multi_block_300B", bytes((i * 37 + 11) & 0xFF for i in range(300)), b""),
        ("with_context", b"Pure ML-DSA-87 with explicit context string", b"Chip_Design_MLDSA87_Ctx"),
    ]

    with tempfile.TemporaryDirectory() as td:
        tdir = Path(td)
        for k_idx in range(2):
            key_pem = tdir / f"key_{k_idx}.pem"
            pub_pem = tdir / f"pub_{k_idx}.pem"
            subprocess.run([openssl_bin, "genpkey", "-algorithm", "ML-DSA-87", "-out", str(key_pem)], check=True)
            subprocess.run([openssl_bin, "pkey", "-in", str(key_pem), "-pubout", "-out", str(pub_pem)], check=True)
            txt = subprocess.check_output([openssl_bin, "pkey", "-in", str(key_pem), "-text", "-noout"], text=True)
            seed, ossl_sk, ossl_pk = parse_openssl_pkey_text(txt)
            assert len(seed) == 32 and len(ossl_sk) == SK_BYTES and len(ossl_pk) == PK_BYTES

            # 1. Byte-exact KeyGen cross-check
            py_pk, py_sk = keygen_internal(seed)
            assert py_pk == ossl_pk, f"KeyGen pk mismatch on key {k_idx}"
            assert py_sk == ossl_sk, f"KeyGen sk mismatch on key {k_idx}"
            print(f"  [key {k_idx}] KeyGen byte-exact match vs OpenSSL (pk={len(py_pk)}B, sk={len(py_sk)}B)")

            # 1b. Empty-message Pure ML-DSA roundtrip in Python (OpenSSL CLI rejects 0-byte -rawin files)
            empty_sig = sign(py_sk, b"", ctx=b"", deterministic=True)
            assert verify(py_pk, b"", empty_sig, ctx=b"")
            assert not verify(py_pk, b"\x00", empty_sig, ctx=b"")

            # 2. Byte-exact deterministic Sign + Verify cross-check
            for name, msg, ctx in messages:
                msg_f = tdir / f"msg_{k_idx}_{name}.bin"
                sig_ossl_f = tdir / f"sig_ossl_{k_idx}_{name}.bin"
                msg_f.write_bytes(msg)

                sign_cmd = [
                    openssl_bin, "pkeyutl", "-sign", "-rawin",
                    "-inkey", str(key_pem),
                    "-in", str(msg_f), "-out", str(sig_ossl_f),
                    "-pkeyopt", "deterministic:1",
                ]
                if ctx:
                    sign_cmd += ["-pkeyopt", f"context-string:{ctx.decode('ascii')}"]
                subprocess.run(sign_cmd, check=True)
                ossl_sig = sig_ossl_f.read_bytes()
                assert len(ossl_sig) == SIG_BYTES

                m_prime = b"\x00" + bytes([len(ctx)]) + ctx + msg
                py_sig, iters = sign_internal_with_stats(py_sk, m_prime, b"\x00" * 32)
                assert py_sig == ossl_sig, f"Deterministic Sign mismatch on key {k_idx}, msg={name}"
                assert verify(py_pk, msg, ossl_sig, ctx=ctx), f"Python verify failed on {name}"

                # 3. Hedged Python Sign -> OpenSSL Verify
                hedged_sig = sign(py_sk, msg, ctx=ctx, deterministic=False)
                assert verify(py_pk, msg, hedged_sig, ctx=ctx)
                sig_py_f = tdir / f"sig_py_{k_idx}_{name}.bin"
                sig_py_f.write_bytes(hedged_sig)
                ver_cmd = [
                    openssl_bin, "pkeyutl", "-verify", "-rawin",
                    "-pubin", "-inkey", str(pub_pem),
                    "-in", str(msg_f), "-sigfile", str(sig_py_f),
                ]
                if ctx:
                    ver_cmd += ["-pkeyopt", f"context-string:{ctx.decode('ascii')}"]
                res = subprocess.run(ver_cmd, capture_output=True, text=True, check=True)
                assert "Signature Verified Successfully" in res.stdout

                # 4. Tamper rejection checks (c_tilde, z, h, wrong ctx, wrong msg)
                for pos in (0, 64, SIG_BYTES - 1):
                    tampered = bytearray(ossl_sig)
                    tampered[pos] ^= 0x01
                    assert not verify(py_pk, msg, bytes(tampered), ctx=ctx)
                assert not verify(py_pk, msg + b"\x00", ossl_sig, ctx=ctx)
                assert not verify(py_pk, msg, ossl_sig, ctx=ctx + b"x")

                print(f"  [key {k_idx}] {name:18s}: det-Sign BYTE-EXACT (iters={iters}), hedged-Sign->OSSL Verify OK, tamper REJECT")

            # 5. Internal mode (message-encoding:0) byte-exact check against OpenSSL 3.5+
            raw_msg = b"FIPS204_INTERNAL_RAW_MESSAGE_VECTOR"
            raw_f = tdir / f"raw_{k_idx}.bin"
            raw_sig_f = tdir / f"raw_sig_{k_idx}.bin"
            raw_f.write_bytes(raw_msg)
            subprocess.run([
                openssl_bin, "pkeyutl", "-sign", "-rawin",
                "-inkey", str(key_pem), "-in", str(raw_f), "-out", str(raw_sig_f),
                "-pkeyopt", "deterministic:1", "-pkeyopt", "message-encoding:0",
            ], check=True)
            ossl_raw_sig = raw_sig_f.read_bytes()
            py_raw_sig, raw_iters = sign_internal_with_stats(py_sk, raw_msg, b"\x00" * 32)
            assert py_raw_sig == ossl_raw_sig, "Internal (message-encoding:0) Sign mismatch vs OpenSSL!"
            assert verify_internal(py_pk, raw_msg, ossl_raw_sig)
            print(f"  [key {k_idx}] internal-raw-mode : det-Sign BYTE-EXACT (iters={raw_iters}), Verify_internal OK")

    print("PASS test_openssl_oracle: 100% byte-exact KeyGen, Pure+Internal Sign (det/hedged), Verify & tamper checks!")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--require-oracle", action="store_true")
    args = ap.parse_args()

    test_primitives()
    ossl = find_openssl()
    if ossl:
        test_openssl_oracle(ossl)
    elif args.require_oracle:
        print("FAIL: OpenSSL 3.5+ required but not found.")
        raise SystemExit(2)
    else:
        print("SKIP OpenSSL 3.5+ oracle (not installed).")


if __name__ == "__main__":
    main()
