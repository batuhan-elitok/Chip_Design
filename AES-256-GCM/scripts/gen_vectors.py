#!/usr/bin/env python3
"""Generate verified NIST + OpenSSL 3.5.4 golden vector files for AES-256 Core and AES-256-GCM RTL testbenches."""
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'model'))

from aes256_gcm_ref import (
    NIST_FIPS197_C3,
    NIST_GCM_TEST_CASES,
    OpenSSLAes256Oracle,
    aes256_encrypt_block,
    aes256_gcm_encrypt,
)


def bytes_to_beats(data: bytes):
    beats = []
    for off in range(0, len(data), 16):
        chunk = data[off:off+16]
        n = len(chunk)
        padded = chunk + b'\x00' * (16 - n)
        keep = ((1 << n) - 1) << (16 - n)
        beats.append((padded, keep))
    return beats


def main():
    vec_dir = ROOT / 'tb' / 'vectors'
    vec_dir.mkdir(parents=True, exist_ok=True)
    oracle = OpenSSLAes256Oracle()
    assert oracle.available, 'OpenSSL libcrypto required to generate cross-verified golden vectors'

    # 1. AES-256 Core vectors (FIPS 197 + corner cases + 64 random OpenSSL-verified)
    core_vecs = [
        NIST_FIPS197_C3,
        (b'\x00' * 32, b'\x00' * 16, aes256_encrypt_block(b'\x00' * 32, b'\x00' * 16)),
        (b'\xff' * 32, b'\xff' * 16, aes256_encrypt_block(b'\xff' * 32, b'\xff' * 16)),
        (bytes(range(32)), bytes(range(16)), aes256_encrypt_block(bytes(range(32)), bytes(range(16)))),
    ]
    rng = random.Random(0x256C04E1)
    for _ in range(64):
        k = rng.randbytes(32)
        p = rng.randbytes(16)
        c = aes256_encrypt_block(k, p)
        assert c == oracle.ecb_encrypt(k, p)
        core_vecs.append((k, p, c))

    lines = [str(len(core_vecs))]
    for k, p, c in core_vecs:
        assert c == oracle.ecb_encrypt(k, p)
        lines.append(f'{k.hex()} {p.hex()} {c.hex()}')
    (vec_dir / 'aes256_core_vectors.txt').write_text('\n'.join(lines) + '\n', encoding='utf-8')

    # 2. AES-256-GCM vectors (NIST TC 13..16 + boundary lengths + 12 random OpenSSL-verified)
    gcm_vecs = []
    for name, key, iv, aad, pt, exp_ct, exp_tag in NIST_GCM_TEST_CASES:
        ct, tag = oracle.gcm_encrypt(key, iv, aad, pt)
        assert ct == exp_ct and tag == exp_tag
        gcm_vecs.append((name, key, iv, aad, pt, ct, tag))

    boundary_specs = [
        ('EDGE_0A_1P',   0,  1),
        ('EDGE_1A_0P',   1,  0),   # GMAC-only 1 byte
        ('EDGE_16A_0P', 16,  0),   # GMAC-only full block
        ('EDGE_15A_15P',15, 15),   # Both 15B partial
        ('EDGE_16A_16P',16, 16),   # Both exact 1 block
        ('EDGE_17A_31P',17, 31),   # Multi-block + partial
        ('EDGE_32A_48P',32, 48),   # Multi-block exact
        ('EDGE_45A_53P',45, 53),   # Odd multi-block
    ]
    rng_g = random.Random(0x6C425600)
    for name, alen, plen in boundary_specs:
        key = rng_g.randbytes(32)
        iv  = rng_g.randbytes(12)
        aad = rng_g.randbytes(alen)
        pt  = rng_g.randbytes(plen)
        ct_py, tag_py = aes256_gcm_encrypt(key, iv, aad, pt)
        ct_os, tag_os = oracle.gcm_encrypt(key, iv, aad, pt)
        assert ct_py == ct_os and tag_py == tag_os
        gcm_vecs.append((name, key, iv, aad, pt, ct_py, tag_py))

    for i in range(12):
        key = rng_g.randbytes(32)
        iv  = rng_g.randbytes(12)
        aad = rng_g.randbytes(rng_g.randint(0, 65))
        pt  = rng_g.randbytes(rng_g.randint(0, 96))
        ct_py, tag_py = aes256_gcm_encrypt(key, iv, aad, pt)
        ct_os, tag_os = oracle.gcm_encrypt(key, iv, aad, pt)
        assert ct_py == ct_os and tag_py == tag_os
        gcm_vecs.append((f'RAND_{i:02d}', key, iv, aad, pt, ct_py, tag_py))

    glines = [str(len(gcm_vecs))]
    for name, key, iv, aad, pt, ct, tag in gcm_vecs:
        aad_beats = bytes_to_beats(aad)
        pt_beats  = bytes_to_beats(pt)
        ct_beats  = bytes_to_beats(ct)
        assert len(pt_beats) == len(ct_beats)
        glines.append(f'{key.hex()} {iv.hex()} {len(aad_beats)} {len(pt_beats)} {tag.hex()}')
        for blk, keep in aad_beats:
            glines.append(f'{blk.hex()} {keep:04x}')
        for (pblk, pkeep), (cblk, ckeep) in zip(pt_beats, ct_beats):
            assert pkeep == ckeep
            glines.append(f'{pblk.hex()} {cblk.hex()} {pkeep:04x}')
    (vec_dir / 'aes256_gcm_vectors.txt').write_text('\n'.join(glines) + '\n', encoding='utf-8')
    print(f'Generated {len(core_vecs)} AES-256 core vectors and {len(gcm_vecs)} AES-256-GCM vectors (OpenSSL {oracle.version()} verified)')


if __name__ == '__main__':
    main()
