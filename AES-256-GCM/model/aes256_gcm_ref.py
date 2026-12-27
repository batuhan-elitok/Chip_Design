#!/usr/bin/env python3
"""Independent NIST FIPS 197 (AES-256) and NIST SP 800-38D (AES-256-GCM) reference model
with live OpenSSL 3.5.4 (libcrypto EVP) differential oracle verification."""
import argparse
import ctypes
import os
import random
import sys
from pathlib import Path

# NIST FIPS 197 Forward S-Box
SBOX = [
    0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
    0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
    0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
    0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
    0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
    0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
    0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
    0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
    0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
    0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
    0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
    0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
    0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
    0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
    0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
    0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16,
]

RCON = [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40]


def _xtime(a: int) -> int:
    return ((a << 1) ^ 0x1b) & 0xff if (a & 0x80) else ((a << 1) & 0xff)


def aes256_expand_key(key: bytes) -> list[bytes]:
    assert len(key) == 32
    w = [list(key[i:i+4]) for i in range(0, 32, 4)]
    for i in range(8, 60):
        temp = list(w[i - 1])
        if i % 8 == 0:
            temp = [SBOX[b] for b in (temp[1:] + temp[:1])]
            temp[0] ^= RCON[i // 8]
        elif i % 8 == 4:
            temp = [SBOX[b] for b in temp]
        w.append([w[i - 8][j] ^ temp[j] for j in range(4)])
    return [bytes(b for word in w[r*4:(r+1)*4] for b in word) for r in range(15)]


def aes256_encrypt_block(key: bytes, block: bytes) -> bytes:
    assert len(key) == 32 and len(block) == 16
    rks = aes256_expand_key(key)
    s = [block[i] ^ rks[0][i] for i in range(16)]
    for r in range(1, 15):
        # SubBytes
        s = [SBOX[b] for b in s]
        # ShiftRows (column-major)
        s = [
            s[0],  s[5],  s[10], s[15],
            s[4],  s[9],  s[14], s[3],
            s[8],  s[13], s[2],  s[7],
            s[12], s[1],  s[6],  s[11],
        ]
        # MixColumns (rounds 1..13)
        if r < 14:
            out = [0] * 16
            for c in range(4):
                a0, a1, a2, a3 = s[4*c:4*c+4]
                out[4*c + 0] = _xtime(a0) ^ _xtime(a1) ^ a1 ^ a2 ^ a3
                out[4*c + 1] = a0 ^ _xtime(a1) ^ _xtime(a2) ^ a2 ^ a3
                out[4*c + 2] = a0 ^ a1 ^ _xtime(a2) ^ _xtime(a3) ^ a3
                out[4*c + 3] = _xtime(a0) ^ a0 ^ a1 ^ a2 ^ _xtime(a3)
            s = out
        # AddRoundKey
        rk = rks[r]
        s = [s[i] ^ rk[i] for i in range(16)]
    return bytes(s)


def gf128_mul(x: int, y: int) -> int:
    """NIST SP 800-38D Algorithm 1 multiplication in GF(2^128)."""
    R = 0xE1000000000000000000000000000000
    z = 0
    v = y
    for i in range(128):
        if (x >> (127 - i)) & 1:
            z ^= v
        if v & 1:
            v = (v >> 1) ^ R
        else:
            v >>= 1
    return z


def ghash(h: int, aad: bytes, ct: bytes) -> int:
    y = 0
    for buf in (aad, ct):
        for off in range(0, len(buf), 16):
            blk = buf[off:off+16]
            if len(blk) < 16:
                blk = blk + b'\x00' * (16 - len(blk))
            y = gf128_mul(y ^ int.from_bytes(blk, 'big'), h)
    len_blk = ((len(aad) * 8) << 64) | (len(ct) * 8)
    return gf128_mul(y ^ len_blk, h)


def aes256_gcm_encrypt(key: bytes, iv: bytes, aad: bytes, pt: bytes) -> tuple[bytes, bytes]:
    assert len(key) == 32 and len(iv) == 12
    h = int.from_bytes(aes256_encrypt_block(key, b'\x00' * 16), 'big')
    j0 = iv + b'\x00\x00\x00\x01'
    ek_j0 = int.from_bytes(aes256_encrypt_block(key, j0), 'big')

    ct = bytearray()
    ctr = 2
    for off in range(0, len(pt), 16):
        cb = iv + ctr.to_bytes(4, 'big')
        ctr = (ctr + 1) & 0xffffffff
        ks = aes256_encrypt_block(key, cb)
        chunk = pt[off:off+16]
        ct.extend(bytes(a ^ b for a, b in zip(chunk, ks)))
    ct_bytes = bytes(ct)
    s = ghash(h, aad, ct_bytes)
    tag = (s ^ ek_j0).to_bytes(16, 'big')
    return ct_bytes, tag


def aes256_gcm_decrypt(key: bytes, iv: bytes, aad: bytes, ct: bytes, tag: bytes) -> tuple[bytes, bool]:
    assert len(key) == 32 and len(iv) == 12 and len(tag) == 16
    h = int.from_bytes(aes256_encrypt_block(key, b'\x00' * 16), 'big')
    j0 = iv + b'\x00\x00\x00\x01'
    ek_j0 = int.from_bytes(aes256_encrypt_block(key, j0), 'big')
    calc_tag = (ghash(h, aad, ct) ^ ek_j0).to_bytes(16, 'big')

    pt = bytearray()
    ctr = 2
    for off in range(0, len(ct), 16):
        cb = iv + ctr.to_bytes(4, 'big')
        ctr = (ctr + 1) & 0xffffffff
        ks = aes256_encrypt_block(key, cb)
        chunk = ct[off:off+16]
        pt.extend(bytes(a ^ b for a, b in zip(chunk, ks)))
    ok = (calc_tag == tag)
    return bytes(pt), ok


class OpenSSLAes256Oracle:
    """Live OpenSSL 3.5+ libcrypto EVP oracle for AES-256-ECB and AES-256-GCM."""
    EVP_CTRL_GCM_SET_IVLEN = 0x9
    EVP_CTRL_GCM_GET_TAG   = 0x10
    EVP_CTRL_GCM_SET_TAG   = 0x11

    def __init__(self):
        self.lib = self._load_lib()
        if self.lib is None:
            return
        self.lib.OpenSSL_version.argtypes = [ctypes.c_int]
        self.lib.OpenSSL_version.restype  = ctypes.c_char_p
        self.lib.EVP_CIPHER_CTX_new.restype = ctypes.c_void_p
        self.lib.EVP_CIPHER_CTX_free.argtypes = [ctypes.c_void_p]
        self.lib.EVP_aes_256_gcm.restype = ctypes.c_void_p
        self.lib.EVP_aes_256_ecb.restype = ctypes.c_void_p
        self.lib.EVP_EncryptInit_ex.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        self.lib.EVP_DecryptInit_ex.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        self.lib.EVP_CIPHER_CTX_ctrl.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
        self.lib.EVP_CIPHER_CTX_set_padding.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.lib.EVP_EncryptUpdate.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int), ctypes.c_char_p, ctypes.c_int]
        self.lib.EVP_EncryptFinal_ex.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int)]
        self.lib.EVP_DecryptUpdate.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int), ctypes.c_char_p, ctypes.c_int]
        self.lib.EVP_DecryptFinal_ex.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int)]

    @staticmethod
    def _load_lib():
        candidates = [
            os.environ.get('OPENSSL_LIBCRYPTO', ''),
            r'C:\Program Files\Git\mingw64\bin\libcrypto-3-x64.dll',
            'libcrypto-3-x64.dll',
            'libcrypto.so.3',
            'libcrypto.dylib',
        ]
        for cand in candidates:
            if not cand:
                continue
            try:
                if os.path.isabs(cand) and not Path(cand).exists():
                    continue
                return ctypes.CDLL(cand)
            except OSError:
                continue
        return None

    @property
    def available(self) -> bool:
        return self.lib is not None

    def version(self) -> str:
        return self.lib.OpenSSL_version(0).decode('utf-8', errors='replace')

    def ecb_encrypt(self, key: bytes, block: bytes) -> bytes:
        ctx = self.lib.EVP_CIPHER_CTX_new()
        try:
            assert self.lib.EVP_EncryptInit_ex(ctx, self.lib.EVP_aes_256_ecb(), None, key, None) == 1
            self.lib.EVP_CIPHER_CTX_set_padding(ctx, 0)
            out = ctypes.create_string_buffer(32)
            outlen = ctypes.c_int(0)
            assert self.lib.EVP_EncryptUpdate(ctx, out, ctypes.byref(outlen), block, len(block)) == 1
            finlen = ctypes.c_int(0)
            assert self.lib.EVP_EncryptFinal_ex(ctx, out, ctypes.byref(finlen)) == 1
            return out.raw[:outlen.value]
        finally:
            self.lib.EVP_CIPHER_CTX_free(ctx)

    def gcm_encrypt(self, key: bytes, iv: bytes, aad: bytes, pt: bytes) -> tuple[bytes, bytes]:
        ctx = self.lib.EVP_CIPHER_CTX_new()
        try:
            assert self.lib.EVP_EncryptInit_ex(ctx, self.lib.EVP_aes_256_gcm(), None, None, None) == 1
            assert self.lib.EVP_CIPHER_CTX_ctrl(ctx, self.EVP_CTRL_GCM_SET_IVLEN, len(iv), None) == 1
            assert self.lib.EVP_EncryptInit_ex(ctx, None, None, key, iv) == 1
            outlen = ctypes.c_int(0)
            if aad:
                assert self.lib.EVP_EncryptUpdate(ctx, None, ctypes.byref(outlen), aad, len(aad)) == 1
            out = ctypes.create_string_buffer(max(len(pt) + 16, 16))
            ct_len = ctypes.c_int(0)
            if pt:
                assert self.lib.EVP_EncryptUpdate(ctx, out, ctypes.byref(ct_len), pt, len(pt)) == 1
            fin = ctypes.create_string_buffer(16)
            fin_len = ctypes.c_int(0)
            assert self.lib.EVP_EncryptFinal_ex(ctx, fin, ctypes.byref(fin_len)) == 1
            tag = ctypes.create_string_buffer(16)
            assert self.lib.EVP_CIPHER_CTX_ctrl(ctx, self.EVP_CTRL_GCM_GET_TAG, 16, tag) == 1
            return out.raw[:ct_len.value] + fin.raw[:fin_len.value], tag.raw
        finally:
            self.lib.EVP_CIPHER_CTX_free(ctx)

    def gcm_decrypt(self, key: bytes, iv: bytes, aad: bytes, ct: bytes, tag: bytes) -> tuple[bytes, bool]:
        ctx = self.lib.EVP_CIPHER_CTX_new()
        try:
            assert self.lib.EVP_DecryptInit_ex(ctx, self.lib.EVP_aes_256_gcm(), None, None, None) == 1
            assert self.lib.EVP_CIPHER_CTX_ctrl(ctx, self.EVP_CTRL_GCM_SET_IVLEN, len(iv), None) == 1
            assert self.lib.EVP_DecryptInit_ex(ctx, None, None, key, iv) == 1
            outlen = ctypes.c_int(0)
            if aad:
                assert self.lib.EVP_DecryptUpdate(ctx, None, ctypes.byref(outlen), aad, len(aad)) == 1
            out = ctypes.create_string_buffer(max(len(ct) + 16, 16))
            pt_len = ctypes.c_int(0)
            if ct:
                assert self.lib.EVP_DecryptUpdate(ctx, out, ctypes.byref(pt_len), ct, len(ct)) == 1
            tag_buf = ctypes.create_string_buffer(tag, 16)
            assert self.lib.EVP_CIPHER_CTX_ctrl(ctx, self.EVP_CTRL_GCM_SET_TAG, 16, tag_buf) == 1
            fin = ctypes.create_string_buffer(16)
            fin_len = ctypes.c_int(0)
            rc = self.lib.EVP_DecryptFinal_ex(ctx, fin, ctypes.byref(fin_len))
            return out.raw[:pt_len.value] + fin.raw[:fin_len.value], (rc == 1)
        finally:
            self.lib.EVP_CIPHER_CTX_free(ctx)


# Official NIST FIPS 197 Appendix C.3 & NIST SP 800-38D (GCM Spec Test Cases 13..16)
NIST_FIPS197_C3 = (
    bytes.fromhex('000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f'),
    bytes.fromhex('00112233445566778899aabbccddeeff'),
    bytes.fromhex('8ea2b7ca516745bfeafc49904b496089'),
)

NIST_GCM_TEST_CASES = [
    # Test Case 13: 256-bit key, 96-bit IV, 0B AAD, 0B PT
    (
        'NIST_GCM_TC13',
        bytes.fromhex('00' * 32),
        bytes.fromhex('00' * 12),
        b'',
        b'',
        b'',
        bytes.fromhex('530f8afbc74536b9a963b4f1c4cb738b'),
    ),
    # Test Case 14: 256-bit key, 96-bit IV, 0B AAD, 16B PT
    (
        'NIST_GCM_TC14',
        bytes.fromhex('00' * 32),
        bytes.fromhex('00' * 12),
        b'',
        bytes.fromhex('00' * 16),
        bytes.fromhex('cea7403d4d606b6e074ec5d3baf39d18'),
        bytes.fromhex('d0d1c8a799996bf0265b98b5d48ab919'),
    ),
    # Test Case 15: 256-bit key, 96-bit IV, 0B AAD, 64B PT
    (
        'NIST_GCM_TC15',
        bytes.fromhex('feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308'),
        bytes.fromhex('cafebabefacedbaddecaf888'),
        b'',
        bytes.fromhex(
            'd9313225f88406e5a55909c5aff5269a'
            '86a7a9531534f7da2e4c303d8a318a72'
            '1c3c0c95956809532fcf0e2449a6b525'
            'b16aedf5aa0de657ba637b391aafd255'
        ),
        bytes.fromhex(
            '522dc1f099567d07f47f37a32a84427d'
            '643a8cdcbfe5c0c97598a2bd2555d1aa'
            '8cb08e48590dbb3da7b08b1056828838'
            'c5f61e6393ba7a0abcc9f662898015ad'
        ),
        bytes.fromhex('b094dac5d93471bdec1a502270e3cc6c'),
    ),
    # Test Case 16: 256-bit key, 96-bit IV, 20B AAD, 60B PT (partial last AAD & PT blocks!)
    (
        'NIST_GCM_TC16',
        bytes.fromhex('feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308'),
        bytes.fromhex('cafebabefacedbaddecaf888'),
        bytes.fromhex('feedfacedeadbeeffeedfacedeadbeefabaddad2'),
        bytes.fromhex(
            'd9313225f88406e5a55909c5aff5269a'
            '86a7a9531534f7da2e4c303d8a318a72'
            '1c3c0c95956809532fcf0e2449a6b525'
            'b16aedf5aa0de657ba637b39'
        ),
        bytes.fromhex(
            '522dc1f099567d07f47f37a32a84427d'
            '643a8cdcbfe5c0c97598a2bd2555d1aa'
            '8cb08e48590dbb3da7b08b1056828838'
            'c5f61e6393ba7a0abcc9f662'
        ),
        bytes.fromhex('76fc6ece0f4e1768cddf8853bb2d551b'),
    ),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--require-oracle', action='store_true')
    args = ap.parse_args()

    # 1. NIST FIPS 197 Appendix C.3
    k, p, exp_c = NIST_FIPS197_C3
    assert aes256_encrypt_block(k, p) == exp_c, 'FIPS 197 C.3 mismatch'
    print('PASS NIST FIPS 197 Appendix C.3 (AES-256 block cipher)')

    # 2. NIST SP 800-38D Test Cases 13..16
    for name, key, iv, aad, pt, exp_ct, exp_tag in NIST_GCM_TEST_CASES:
        ct, tag = aes256_gcm_encrypt(key, iv, aad, pt)
        assert ct == exp_ct and tag == exp_tag, f'{name} encrypt mismatch'
        dec_pt, ok = aes256_gcm_decrypt(key, iv, aad, ct, tag)
        assert ok and dec_pt == pt, f'{name} decrypt mismatch'
        bad_tag = bytes([tag[0] ^ 1]) + tag[1:]
        _, ok_bad = aes256_gcm_decrypt(key, iv, aad, ct, bad_tag)
        assert not ok_bad, f'{name} tamper did not fail'
    print('PASS NIST SP 800-38D Test Cases 13..16 (AES-256-GCM encrypt/decrypt/tamper)')

    # 3. Live OpenSSL 3.5+ differential checks
    oracle = OpenSSLAes256Oracle()
    if not oracle.available:
        if args.require_oracle:
            print('ERROR: OpenSSL libcrypto unavailable', file=sys.stderr)
            return 2
        print('SKIP OpenSSL differential checks (libcrypto not found)')
        return 0

    print(f'OpenSSL live oracle: {oracle.version()}')
    assert oracle.ecb_encrypt(k, p) == exp_c
    for name, key, iv, aad, pt, exp_ct, exp_tag in NIST_GCM_TEST_CASES:
        oct_, otag = oracle.gcm_encrypt(key, iv, aad, pt)
        assert oct_ == exp_ct and otag == exp_tag, f'OpenSSL mismatch on {name}'

    rng = random.Random(0xA256C45A)
    for i in range(100):
        key = rng.randbytes(32)
        iv  = rng.randbytes(12)
        aad_len = i if i < 20 else rng.randint(0, 80)
        pt_len  = (i % 19) if i < 35 else rng.randint(0, 128)
        aad = rng.randbytes(aad_len)
        pt  = rng.randbytes(pt_len)
        ct_py, tag_py = aes256_gcm_encrypt(key, iv, aad, pt)
        ct_os, tag_os = oracle.gcm_encrypt(key, iv, aad, pt)
        assert ct_py == ct_os and tag_py == tag_os, f'Random GCM mismatch #{i}'
        pt_os, ok_os = oracle.gcm_decrypt(key, iv, aad, ct_py, tag_py)
        assert ok_os and pt_os == pt, f'OpenSSL decrypt mismatch #{i}'
        # Also verify AES-256 ECB directly
        blk = rng.randbytes(16)
        assert aes256_encrypt_block(key, blk) == oracle.ecb_encrypt(key, blk)
    print('PASS OpenSSL 3.5+ differential check: 100 random AES-256-ECB + 100 random AES-256-GCM vectors')
    return 0


if __name__ == '__main__':
    sys.exit(main())
