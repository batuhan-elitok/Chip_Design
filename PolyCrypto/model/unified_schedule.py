"""Persistent shared scratch and actual unified ML-KEM-1024 ROM interpreter.
Functional model, not HDL or physical zeroization.
"""
from pathlib import Path
import hashlib
import re
from ntt import transform, multiply_ntts, Q
from mlkem_aux import cbd2, rejection, encode, decode, compress, decompress

ROOT = Path(__file__).resolve().parents[1]

K = 4
INPUT = (64, 1600, 4736)
OUTPUT = (4736, 1600, 32)
BASE = (192, 1760, 6496)
MEM_BYTES = 8192
POLY_SLOTS = 16


def load_roms():
    programs = [[], [], []]
    rows = re.findall(
        r"10'd(\d+): instr=60'h([0-9a-f]{15});",
        (ROOT / 'rtl/mlkem_unified_rom.v').read_text(encoding='utf-8'),
    )
    for addr, h in rows:
        job, pc = divmod(int(addr), 256)
        assert job < 3 and pc == len(programs[job])
        w = int(h, 16)
        programs[job].append(
            ((w >> 56) & 15, (w >> 52) & 15, *((w >> j) & 8191 for j in (39, 26, 13, 0)))
        )
    assert all(len(p) > 0 for p in programs)
    return programs


class UnifiedSchedule:
    def __init__(self):
        self.mem = [0] * MEM_BYTES
        self.polys = [[0] * 256 for _ in range(POLY_SLOTS)]
        self.programs = load_roms()
        self.wipes = 0

    def clean(self):
        return not any(self.mem) and not any(any(p) for p in self.polys)

    def wipe(self):
        self.mem[:] = [0] * MEM_BYTES
        for p in self.polys:
            p[:] = [0] * 256
        self.wipes += 1

    def run(self, operation, data, *, last_at=None, force_rejection_failure=None, abort_pc=None, rom=None):
        try:
            if type(operation) != int or operation not in range(3) or not isinstance(data, bytes):
                raise ValueError('operation/type')
            if len(data) != INPUT[operation] or (last_at is not None and last_at != len(data) - 1):
                raise ValueError('frame size/last')
            return self._execute(operation, data, force_rejection_failure, abort_pc, rom)
        finally:
            self.wipe()

    def _execute(self, operation, data, force_rejection_failure, abort_pc, rom):
        mem = self.mem
        polys = self.polys
        initialized = set(range(len(data)))
        poly_init = set()
        mem[:len(data)] = data
        trace = []
        rejections = 0
        mismatch = None
        program = self.programs[operation] if rom is None else rom

        def read(a, n):
            assert 0 <= a <= a + n <= len(mem) and all(i in initialized for i in range(a, a + n)), (a, n)
            return bytes(mem[a:a + n])

        def write(a, d):
            assert 0 <= a <= a + len(d) <= len(mem)
            mem[a:a + len(d)] = d
            initialized.update(range(a, a + len(d)))

        def poly(a):
            assert 0 <= a < POLY_SLOTS and a in poly_init, a
            return polys[a]

        def put(a, p):
            assert 0 <= a < POLY_SLOTS and len(p) == 256 and all(0 <= x < Q for x in p)
            polys[a][:] = p
            poly_init.add(a)

        for pc, (op, mode, a, b, c, n) in enumerate(program):
            if pc == abort_pc:
                raise ValueError('abort')
            trace.append((op, mode, a, b, c, n))
            if op == 1:
                assert n > 0 and (a + n <= b or b + n <= a)
                write(b, read(a, n))
            elif op == 2:
                assert b < 256
                write(a, bytes([b]))
            elif op == 3:
                assert mode in (0, 1, 3)
                d = read(a, n)
                write(
                    b,
                    hashlib.shake_256(d).digest(32)
                    if mode == 3
                    else (hashlib.sha3_512 if mode else hashlib.sha3_256)(d).digest(),
                )
            elif op == 4:
                assert mode in (0, 1) and n == (33 if mode else 34)
                seed = read(a, n)
                if mode:
                    p = cbd2(hashlib.shake_256(seed).digest(128))
                else:
                    rejections += 1
                    p = rejection(
                        b'\xff' * 840
                        if rejections == force_rejection_failure
                        else hashlib.shake_128(seed).digest(840)
                    )
                if len(p) != 256:
                    raise ValueError('bounded SampleNTT exhausted')
                put(b, p)
            elif op == 5:
                assert mode in (0, 1)
                put(b, transform(poly(a), bool(mode)))
            elif op == 6:
                products = [multiply_ntts(poly(a + i), poly(b + i)) for i in range(K)]
                put(c, [sum(col) % Q for col in zip(*products)])
            elif op == 7:
                put(c, [(x + y) % Q for x, y in zip(poly(a), poly(b))])
            elif op == 8:
                assert n in (0, 1) and 1 <= mode <= 12 and not (n and mode == 12)
                p = poly(a)
                write(b, encode([compress(x, mode) for x in p] if n else p, mode))
            elif op == 10:
                assert n in (0, 1, 2) and 1 <= mode <= 12 and (n != 1 or mode < 12) and (n != 2 or (mode == 12 and operation == 2))
                p, bad = decode(read(a, 32 * mode), mode)
                if bad and n != 2:
                    raise ValueError('noncanonical embedded ek')
                put(b, [decompress(x, mode) for x in p] if n == 1 else p)
            elif op == 11:
                put(c, [(x - y) % Q for x, y in zip(poly(a), poly(b))])
            elif op == 12:
                assert mode in (0, 1) and n == (1568 if mode else 32)
                diff = 0
                for x, y in zip(read(a, n), read(b, n)):
                    diff |= x ^ y
                if mode:
                    mismatch = bool(diff)
                elif diff:
                    raise ValueError('dk hash mismatch')
            elif op == 13:
                assert mismatch is not None and n == 32
                mask = 255 * int(mismatch)
                write(c, bytes((x & (~mask & 255)) | (y & mask) for x, y in zip(read(a, n), read(b, n))))
            elif op == 9:
                assert pc == len(program) - 1 and (operation != 2 or mismatch is not None)
                return read(BASE[operation], OUTPUT[operation]), trace
            else:
                raise ValueError('invalid ROM instruction')
        raise ValueError('missing END')
