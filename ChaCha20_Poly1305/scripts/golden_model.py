"""Independent, dependency-free RFC 8439 ChaCha20-Poly1305 golden model."""

from __future__ import annotations

import hmac
from dataclasses import dataclass


MASK32 = (1 << 32) - 1
POLY_P = (1 << 130) - 5
POLY_R_MASK = 0x0FFFFFFC0FFFFFFC0FFFFFFC0FFFFFFF


def rotl32(value: int, count: int) -> int:
    return ((value << count) | (value >> (32 - count))) & MASK32


def quarter_round(state: list[int], a: int, b: int, c: int, d: int) -> None:
    state[a] = (state[a] + state[b]) & MASK32
    state[d] = rotl32(state[d] ^ state[a], 16)
    state[c] = (state[c] + state[d]) & MASK32
    state[b] = rotl32(state[b] ^ state[c], 12)
    state[a] = (state[a] + state[b]) & MASK32
    state[d] = rotl32(state[d] ^ state[a], 8)
    state[c] = (state[c] + state[d]) & MASK32
    state[b] = rotl32(state[b] ^ state[c], 7)


def chacha20_block(key: bytes, counter: int, nonce: bytes) -> bytes:
    if len(key) != 32 or len(nonce) != 12:
        raise ValueError("ChaCha20 requires a 32-byte key and 12-byte nonce")
    constants = b"expand 32-byte k"
    words = [
        int.from_bytes(constants[i : i + 4], "little") for i in range(0, 16, 4)
    ]
    words += [int.from_bytes(key[i : i + 4], "little") for i in range(0, 32, 4)]
    words += [counter & MASK32]
    words += [int.from_bytes(nonce[i : i + 4], "little") for i in range(0, 12, 4)]

    working = words.copy()
    for _ in range(10):
        quarter_round(working, 0, 4, 8, 12)
        quarter_round(working, 1, 5, 9, 13)
        quarter_round(working, 2, 6, 10, 14)
        quarter_round(working, 3, 7, 11, 15)
        quarter_round(working, 0, 5, 10, 15)
        quarter_round(working, 1, 6, 11, 12)
        quarter_round(working, 2, 7, 8, 13)
        quarter_round(working, 3, 4, 9, 14)

    return b"".join(
        ((working[i] + words[i]) & MASK32).to_bytes(4, "little")
        for i in range(16)
    )


def chacha20_xor(key: bytes, nonce: bytes, data: bytes, counter: int = 1) -> bytes:
    output = bytearray()
    for offset in range(0, len(data), 64):
        stream = chacha20_block(key, counter, nonce)
        chunk = data[offset : offset + 64]
        output.extend(x ^ y for x, y in zip(chunk, stream))
        counter = (counter + 1) & MASK32
    return bytes(output)


def poly1305_mac(one_time_key: bytes, message: bytes) -> bytes:
    if len(one_time_key) != 32:
        raise ValueError("Poly1305 requires a 32-byte one-time key")
    r = int.from_bytes(one_time_key[:16], "little") & POLY_R_MASK
    s = int.from_bytes(one_time_key[16:], "little")
    accumulator = 0
    for offset in range(0, len(message), 16):
        block = message[offset : offset + 16]
        n = int.from_bytes(block + b"\x01", "little")
        accumulator = ((accumulator + n) * r) % POLY_P
    tag = (accumulator + s) & ((1 << 128) - 1)
    return tag.to_bytes(16, "little")


def pad16(data: bytes) -> bytes:
    return b"" if len(data) % 16 == 0 else b"\x00" * (16 - len(data) % 16)


def aead_encrypt(key: bytes, nonce: bytes, aad: bytes, plaintext: bytes) -> tuple[bytes, bytes]:
    one_time_key = chacha20_block(key, 0, nonce)[:32]
    ciphertext = chacha20_xor(key, nonce, plaintext, counter=1)
    mac_data = (
        aad
        + pad16(aad)
        + ciphertext
        + pad16(ciphertext)
        + len(aad).to_bytes(8, "little")
        + len(ciphertext).to_bytes(8, "little")
    )
    return ciphertext, poly1305_mac(one_time_key, mac_data)


def aead_decrypt(
    key: bytes, nonce: bytes, aad: bytes, ciphertext: bytes, tag: bytes
) -> tuple[bytes, bool]:
    expected_ciphertext, expected_tag = aead_encrypt(
        key, nonce, aad, chacha20_xor(key, nonce, ciphertext, counter=1)
    )
    # The round-trip ciphertext check is an internal model invariant.
    if expected_ciphertext != ciphertext:
        raise AssertionError("ChaCha20 round-trip invariant failed")
    valid = hmac.compare_digest(expected_tag, tag)
    return chacha20_xor(key, nonce, ciphertext, counter=1), valid


@dataclass(frozen=True)
class Vector:
    name: str
    aad: bytes
    plaintext: bytes
    expected_ciphertext: bytes
    expected_tag: bytes


def run_self_test() -> None:
    key = bytes.fromhex(
        "808182838485868788898a8b8c8d8e8f"
        "909192939495969798999a9b9c9d9e9f"
    )
    nonce = bytes.fromhex("070000004041424344454647")
    rfc_plaintext = (
        b"Ladies and Gentlemen of the class of '99: If I could offer you only one "
        b"tip for the future, sunscreen would be it."
    )
    rfc_ciphertext = bytes.fromhex(
        "d31a8d34648e60db7b86afbc53ef7ec2"
        "a4aded51296e08fea9e2b5a736ee62d6"
        "3dbea45e8ca9671282fafb69da92728b"
        "1a71de0a9e060b2905d6a5b67ecd3b36"
        "92ddbd7f2d778b8c9803aee328091b58"
        "fab324e4fad675945585808b4831d7bc"
        "3ff4def08e4b7a9de576d26586cec64b"
        "6116"
    )
    sequential64 = bytes(range(64))

    vectors = [
        Vector(
            "RFC8439-2.8.2",
            bytes.fromhex("50515253c0c1c2c3c4c5c6c7"),
            rfc_plaintext,
            rfc_ciphertext,
            bytes.fromhex("1ae10b594f09e26a7e902ecbd0600691"),
        ),
        Vector(
            "empty-plaintext",
            bytes.fromhex("50515253c0c1c2c3c4c5c6c7"),
            b"",
            b"",
            bytes.fromhex("e622e5647a38d967a7ecbcb46c7f675c"),
        ),
        Vector(
            "empty-aad-empty-plaintext",
            b"",
            b"",
            b"",
            bytes.fromhex("a0784d7a4716f3feb4f64e7f4b39bf04"),
        ),
        Vector(
            "exact-64-byte-block",
            b"",
            sequential64,
            bytes.fromhex(
                "9f7aeb5e05f846bd1deb85f03a8c04a1"
                "d1d19a2c1d1478c9c593ca9c499f1dba"
                "6ebfe91b88ab780c90f39824d6f67cc7"
                "4535805d8a5c5b78589dbff42d852566"
            ),
            bytes.fromhex("d30306a99c3f066fd64b5d0622fb0fe5"),
        ),
        Vector(
            "partial-63-byte-block",
            b"",
            sequential64[:63],
            bytes.fromhex(
                "9f7aeb5e05f846bd1deb85f03a8c04a1"
                "d1d19a2c1d1478c9c593ca9c499f1dba"
                "6ebfe91b88ab780c90f39824d6f67cc7"
                "4535805d8a5c5b78589dbff42d8525"
            ),
            bytes.fromhex("239ad1703171ac732de465caecd07f39"),
        ),
        Vector(
            "full-16-byte-aad",
            bytes(range(16)),
            bytes(range(32)),
            bytes.fromhex(
                "9f7aeb5e05f846bd1deb85f03a8c04a1"
                "d1d19a2c1d1478c9c593ca9c499f1dba"
            ),
            bytes.fromhex("8a15b812fd714f338e81884ab36ae2f1"),
        ),
    ]

    passed = 0
    for vector in vectors:
        ciphertext, tag = aead_encrypt(key, nonce, vector.aad, vector.plaintext)
        ok = ciphertext == vector.expected_ciphertext and tag == vector.expected_tag
        recovered, auth_ok = aead_decrypt(key, nonce, vector.aad, ciphertext, tag)
        tampered_ok = not aead_decrypt(
            key, nonce, vector.aad, ciphertext, tag[:-1] + bytes([tag[-1] ^ 1])
        )[1]
        ok = ok and auth_ok and recovered == vector.plaintext and tampered_ok
        print(f"{vector.name}: {'PASS' if ok else 'FAIL'} tag={tag.hex()}")
        if not ok:
            raise AssertionError(f"golden vector failed: {vector.name}")
        passed += 1
    print(f"GOLDEN_MODEL: {passed}/{len(vectors)} PASS")


if __name__ == "__main__":
    run_self_test()

