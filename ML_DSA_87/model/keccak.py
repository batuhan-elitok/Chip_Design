"""Pure Python Keccak-f[1600] and SHAKE128 / SHAKE256 sponge (FIPS 202).

Bit-exact reference for the hardware keccak_sponge.v engine.
"""

from typing import List

RC = [
    0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
    0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
    0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
]

RHO = [
    0,  1, 62, 28, 27,
    36, 44,  6, 55, 20,
     3, 10, 43, 25, 39,
    41, 45, 15, 21,  8,
    18,  2, 61, 56, 14,
]

MASK64 = (1 << 64) - 1


def _rol64(x: int, n: int) -> int:
    return ((x << n) | (x >> (64 - n))) & MASK64


def keccak_f1600(state: List[int]) -> List[int]:
    a = list(state)
    for rnd in range(24):
        c = [a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20] for x in range(5)]
        d = [c[(x - 1) % 5] ^ _rol64(c[(x + 1) % 5], 1) for x in range(5)]
        for i in range(25):
            a[i] ^= d[i % 5]
        b = [0] * 25
        for y in range(5):
            for x in range(5):
                idx = x + 5 * y
                b[y + 5 * ((2 * x + 3 * y) % 5)] = _rol64(a[idx], RHO[idx])
        for y in range(5):
            row = 5 * y
            t = b[row:row + 5]
            for x in range(5):
                a[row + x] = t[x] ^ ((~t[(x + 1) % 5] & MASK64) & t[(x + 2) % 5])
        a[0] ^= RC[rnd]
    return a


class ShakeSponge:
    """Streaming SHAKE128 / SHAKE256 sponge matching keccak_sponge.v."""

    def __init__(self, rate: int, suffix: int = 0x1F):
        self.rate = rate
        self.suffix = suffix
        self.state = [0] * 25
        self.buf = bytearray()
        self.finalized = False
        self.out_buf = bytearray()
        self.out_pos = 0

    def absorb(self, data: bytes) -> "ShakeSponge":
        if self.finalized:
            raise RuntimeError("Cannot absorb after squeeze")
        self.buf.extend(data)
        while len(self.buf) >= self.rate:
            block = self.buf[:self.rate]
            del self.buf[:self.rate]
            self._xor_block(block)
            self.state = keccak_f1600(self.state)
        return self

    def _xor_block(self, block: bytes) -> None:
        for i in range(0, len(block), 8):
            lane = int.from_bytes(block[i:i + 8], "little")
            self.state[i // 8] ^= lane

    def _finalize(self) -> None:
        if self.finalized:
            return
        pad = bytearray(self.buf)
        self.buf.clear()
        pad.append(self.suffix)
        while len(pad) < self.rate:
            pad.append(0)
        pad[self.rate - 1] ^= 0x80
        self._xor_block(pad)
        self.state = keccak_f1600(self.state)
        self.finalized = True
        self._refill_out()

    def _refill_out(self) -> None:
        raw = bytearray()
        for i in range(self.rate // 8):
            raw.extend(self.state[i].to_bytes(8, "little"))
        self.out_buf = raw
        self.out_pos = 0

    def squeeze(self, nbytes: int) -> bytes:
        self._finalize()
        out = bytearray()
        while len(out) < nbytes:
            if self.out_pos == self.rate:
                self.state = keccak_f1600(self.state)
                self._refill_out()
            take = min(nbytes - len(out), self.rate - self.out_pos)
            out.extend(self.out_buf[self.out_pos:self.out_pos + take])
            self.out_pos += take
        return bytes(out)


def shake128(data: bytes, out_len: int) -> bytes:
    return ShakeSponge(168, 0x1F).absorb(data).squeeze(out_len)


def shake256(data: bytes, out_len: int) -> bytes:
    return ShakeSponge(136, 0x1F).absorb(data).squeeze(out_len)
