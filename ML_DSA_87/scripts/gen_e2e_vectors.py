"""Generate end-to-end OpenSSL 3.5.4 + FIPS 204 golden hex vectors for tb_unified & tb_secure_wrapper."""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from model.params import PK_BYTES, SK_BYTES, SIG_BYTES
from model.mldsa87 import keygen_internal, sign_internal_with_stats, verify, verify_internal

VEC_DIR = ROOT / "tb" / "vectors"
VEC_DIR.mkdir(parents=True, exist_ok=True)


def write_hex_u8(path: Path, data: bytes):
    with path.open("w", encoding="utf-8") as f:
        for b in data:
            f.write(f"{b:02x}\n")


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
    return bytes(sections["seed"]), bytes(sections["priv"]), bytes(sections["pub"])


def main():
    ossl = find_openssl()
    msg_pure = b"CNSA 2.0 ML-DSA-87 RTL E2E OpenSSL Vector"  # 41 bytes
    ctx_pure = b"SUBU_ASIC"                                  # 9 bytes
    msg_int = b"FIPS204_INTERNAL_E2E_VECTOR_01"              # 30 bytes
    hedged_rnd = bytes((i * 17 + 5) & 0xFF for i in range(32))

    if ossl:
        with tempfile.TemporaryDirectory() as td:
            tdir = Path(td)
            # Sample a live OpenSSL 3.5+ keypair with 2..6 rejection iterations on Pure Sign
            # so both multi-iteration hardware rejection and fast CI simulation are guaranteed.
            for attempt in range(12):
                key_pem = tdir / f"k_{attempt}.pem"
                subprocess.run([ossl, "genpkey", "-algorithm", "ML-DSA-87", "-out", str(key_pem)], check=True)
                txt = subprocess.check_output([ossl, "pkey", "-in", str(key_pem), "-text", "-noout"], text=True)
                seed, sk, pk = parse_openssl_pkey_text(txt)

                m_prime_pure = b"\x00" + bytes([len(ctx_pure)]) + ctx_pure + msg_pure
                py_sig_pure, it_pure = sign_internal_with_stats(sk, m_prime_pure, b"\x00" * 32)
                py_sig_int, it_int = sign_internal_with_stats(sk, msg_int, b"\x00" * 32)
                sig_hedged, it_hedged = sign_internal_with_stats(sk, m_prime_pure, hedged_rnd)
                if 2 <= it_pure <= 6 and it_int <= 5 and it_hedged <= 5:
                    break

            # Pure deterministic Sign with context via OpenSSL
            mp_f = tdir / "mp.bin"
            sp_f = tdir / "sp.bin"
            mp_f.write_bytes(msg_pure)
            subprocess.run([
                ossl, "pkeyutl", "-sign", "-rawin", "-inkey", str(key_pem),
                "-in", str(mp_f), "-out", str(sp_f),
                "-pkeyopt", "deterministic:1",
                "-pkeyopt", f"context-string:{ctx_pure.decode('ascii')}",
            ], check=True)
            sig_pure = sp_f.read_bytes()

            # Internal deterministic Sign (message-encoding:0) via OpenSSL
            mi_f = tdir / "mi.bin"
            si_f = tdir / "si.bin"
            mi_f.write_bytes(msg_int)
            subprocess.run([
                ossl, "pkeyutl", "-sign", "-rawin", "-inkey", str(key_pem),
                "-in", str(mi_f), "-out", str(si_f),
                "-pkeyopt", "deterministic:1",
                "-pkeyopt", "message-encoding:0",
            ], check=True)
            sig_int = si_f.read_bytes()

        # Cross-verify against Python model
        py_pk, py_sk = keygen_internal(seed)
        assert py_pk == pk and py_sk == sk
        assert py_sig_pure == sig_pure
        assert py_sig_int == sig_int
        assert verify(pk, msg_pure, sig_hedged, ctx=ctx_pure)
        src_note = f"OpenSSL ({ossl})"
    else:
        seed = bytes((i * 11 + 3) & 0xFF for i in range(32))
        pk, sk = keygen_internal(seed)
        m_prime_pure = b"\x00" + bytes([len(ctx_pure)]) + ctx_pure + msg_pure
        sig_pure, it_pure = sign_internal_with_stats(sk, m_prime_pure, b"\x00" * 32)
        sig_int, it_int = sign_internal_with_stats(sk, msg_int, b"\x00" * 32)
        sig_hedged, it_hedged = sign_internal_with_stats(sk, m_prime_pure, hedged_rnd)
        assert verify(pk, msg_pure, sig_pure, ctx=ctx_pure)
        assert verify_internal(pk, msg_int, sig_int)
        assert verify(pk, msg_pure, sig_hedged, ctx=ctx_pure)
        src_note = "Python FIPS 204 model"

    assert len(pk) == PK_BYTES and len(sk) == SK_BYTES and len(sig_pure) == SIG_BYTES
    write_hex_u8(VEC_DIR / "e2e_seed.hex", seed)
    write_hex_u8(VEC_DIR / "e2e_pk.hex", pk)
    write_hex_u8(VEC_DIR / "e2e_sk.hex", sk)
    write_hex_u8(VEC_DIR / "e2e_msg_pure.hex", msg_pure)
    write_hex_u8(VEC_DIR / "e2e_ctx_pure.hex", ctx_pure)
    write_hex_u8(VEC_DIR / "e2e_sig_pure.hex", sig_pure)
    write_hex_u8(VEC_DIR / "e2e_msg_int.hex", msg_int)
    write_hex_u8(VEC_DIR / "e2e_sig_int.hex", sig_int)
    write_hex_u8(VEC_DIR / "e2e_hedged_rnd.hex", hedged_rnd)
    write_hex_u8(VEC_DIR / "e2e_sig_hedged.hex", sig_hedged)

    print(
        f"Generated E2E vectors from {src_note}: "
        f"pure_iters={it_pure}, int_iters={it_int}, hedged_iters={it_hedged}"
    )


if __name__ == "__main__":
    main()
