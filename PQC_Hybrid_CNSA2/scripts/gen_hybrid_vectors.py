#!/usr/bin/env python3
"""Generate end-to-end ML-KEM-1024 + AES-256-GCM hybrid golden vector from PolyCrypto's
OpenSSL 3.5+ verified ML-KEM-1024 fixture and live OpenSSL 3.5.4 AES-256-GCM."""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHIP_ROOT = ROOT.parent
sys.path.insert(0, str(CHIP_ROOT / 'AES-256-GCM' / 'model'))

from aes256_gcm_ref import OpenSSLAes256Oracle, aes256_gcm_encrypt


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
    # Read PolyCrypto's verified ML-KEM-1024 KeyGen/Encaps/Decaps vector (read-only)
    unified_path = CHIP_ROOT / 'PolyCrypto' / 'tb' / 'vectors' / 'unified.txt'
    tokens = unified_path.read_text(encoding='utf-8').split()
    it = iter(tokens)
    nvec = int(next(it))
    assert nvec >= 4

    # Vector 0: KeyGen (64B d||z -> 1568B ek || 3168B dk)
    job, ni, no = int(next(it)), int(next(it)), int(next(it))
    assert (job, ni, no) == (0, 64, 4736)
    kg_seed = bytes(int(next(it)) for _ in range(ni))
    kg_out  = bytes(int(next(it)) for _ in range(no))
    ek_exp  = kg_out[:1568]
    dk_exp  = kg_out[1568:]

    # Vector 1: Encaps (1568B ek || 32B m -> 32B ss || 1568B ct)
    job, ni, no = int(next(it)), int(next(it)), int(next(it))
    assert (job, ni, no) == (1, 1600, 1600)
    enc_in  = bytes(int(next(it)) for _ in range(ni))
    enc_out = bytes(int(next(it)) for _ in range(no))
    assert enc_in[:1568] == ek_exp
    enc_m   = enc_in[1568:1600]
    ss_exp  = enc_out[:32]
    ct_exp  = enc_out[32:]

    # Vector 2: Decaps (3168B dk || 1568B ct -> 32B ss)
    job, ni, no = int(next(it)), int(next(it)), int(next(it))
    assert (job, ni, no) == (2, 4736, 32)
    dec_in  = bytes(int(next(it)) for _ in range(ni))
    dec_out = bytes(int(next(it)) for _ in range(no))
    assert dec_in[:3168] == dk_exp and dec_in[3168:] == ct_exp and dec_out == ss_exp

    # Real CNSA 2.0 hybrid payload: 22-byte AAD + 53-byte plaintext (multi-block + partial last blocks!)
    iv  = bytes.fromhex('a1b2c3d4e5f60718293a4b5c')
    aad = b'CNSA2.0-HYBRID-HDR-v1!'        # 22 bytes (2 beats: 16B + 6B)
    pt  = b'Post-quantum ML-KEM-1024 + AES-256-GCM FPGA payload!!'  # 53 bytes (4 beats: 16+16+16+5)
    assert len(aad) == 22 and len(pt) == 53

    oracle = OpenSSLAes256Oracle()
    assert oracle.available, 'OpenSSL 3.5+ libcrypto required for hybrid golden vector'
    ct_py, tag_py = aes256_gcm_encrypt(ss_exp, iv, aad, pt)
    ct_os, tag_os = oracle.gcm_encrypt(ss_exp, iv, aad, pt)
    assert ct_py == ct_os and tag_py == tag_os
    pt_dec, ok = oracle.gcm_decrypt(ss_exp, iv, aad, ct_os, tag_os)
    assert ok and pt_dec == pt

    vec_dir = ROOT / 'tb' / 'vectors'
    vec_dir.mkdir(parents=True, exist_ok=True)

    # Write clean ASCII vector file for tb_pqc_cnsa2_hybrid.sv
    aad_beats = bytes_to_beats(aad)
    pt_beats  = bytes_to_beats(pt)
    ct_beats  = bytes_to_beats(ct_os)

    lines = []
    # 64B KeyGen seed (d||z), 32B Encaps msg (m), 1568B ek, 3168B dk, 1568B ct, 32B ss (for oracle check only)
    lines.append(' '.join(str(b) for b in kg_seed))
    lines.append(' '.join(str(b) for b in enc_m))
    lines.append(' '.join(str(b) for b in ek_exp))
    lines.append(' '.join(str(b) for b in dk_exp))
    lines.append(' '.join(str(b) for b in ct_exp))
    lines.append(f'{iv.hex()} {len(aad_beats)} {len(pt_beats)} {tag_os.hex()}')
    for blk, keep in aad_beats:
        lines.append(f'{blk.hex()} {keep:04x}')
    for (pblk, pkeep), (cblk, ckeep) in zip(pt_beats, ct_beats):
        assert pkeep == ckeep
        lines.append(f'{pblk.hex()} {cblk.hex()} {pkeep:04x}')

    (vec_dir / 'hybrid_cnsa2.txt').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    print(f'Generated hybrid CNSA 2.0 golden vector (ML-KEM-1024 + AES-256-GCM, OpenSSL {oracle.version()} verified)')


if __name__ == '__main__':
    main()
