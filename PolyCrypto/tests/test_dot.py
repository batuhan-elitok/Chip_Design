import sys, random
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from vector_io import check_or_write
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'model'))
from ntt import Q, transform, schoolbook
from mlkem1024 import K, dot, add
from dot_cycle import DotCore

BEATS = K * 128            # 512
VALID_CYCLES = BEATS * 6 + 512   # 3584
INVALID_CYCLES = BEATS * 6 + 256 # 3328


def beats(a, b):
    return [(a[j][i], a[j][i + 1], b[j][i], b[j][i + 1]) for j in range(K) for i in range(0, 256, 2)]


def execute(core, seq, rng=None):
    core.tick(start=True)
    i = cycles = stalls = 0
    out = []
    while not core.done:
        _, ir, ov, data = core.signals()
        valid = ir and i < len(seq) and (rng is None or rng.randrange(4) != 0)
        ready = rng is None or rng.randrange(4) != 0
        if ov and ready:
            out.append(data)
        if ir and not valid or ov and not ready:
            stalls += 1
        core.tick(valid=valid, beat=seq[i] if valid else (0, 0, 0, 0), ready=ready)
        i += int(valid)
        cycles += 1
        assert cycles < 15000
    assert i == BEATS and core.mem == [0] * 256
    assert cycles == (INVALID_CYCLES if core.error else VALID_CYCLES) + stalls, (cycles, stalls)
    return out, stalls


def main():
    rng = random.Random(1024)
    core = DotCore(k=K)
    vectors = []
    stalls = 0
    for i in range(24):
        a, b = (
            [
                ([0] * 256 if i == 0 else [Q - 1] * 256 if i == 1 else [rng.randrange(Q) for _ in range(256)])
                for _ in range(K)
            ]
            for _ in range(2)
        )
        seq = beats(a, b)
        expected = dot(a, b)
        ref = [0] * 256
        for x, y in zip(a, b):
            ref = add(ref, schoolbook(transform(x, True), transform(y, True)))
        assert transform(expected, True) == ref
        out, s = execute(core, seq, None if i == 0 else rng)
        stalls += s
        assert out == expected and not core.error
        vectors.append([*sum((list(t) for t in seq), []), *expected])
    for pos in (0, 127, BEATS - 1):
        bad = seq.copy()
        bad[pos] = (4095, 0, 0, 0)
        out, _ = execute(core, bad)
        assert not out and core.error
    for state in ('IN', 'EX', 'OUT_RD', 'OUT', 'WIPE'):
        core.tick(start=True)
        j = 0
        while core.state != state:
            valid = core.state == 'IN'
            core.tick(
                valid=valid,
                beat=(4095, 0, 0, 0) if state == 'WIPE' and j == 0 else seq[j] if valid else (0, 0, 0, 0),
                ready=True,
            )
            j += int(valid)
            assert not core.done
        core.tick(reset=True)
        out, _ = execute(core, seq)
        assert out == expected and not core.error
    check_or_write(
        ROOT / 'tb/vectors/dot.txt',
        str(len(vectors)) + '\n' + '\n'.join(' '.join(map(str, v)) for v in vectors) + '\n',
    )
    print(
        f'PASS NTT dot (K={K}): 24 independent schoolbook comparisons, {stalls} stalled cycles, '
        f'3 malformed blocks, 5 reset states; {VALID_CYCLES} baseline cycles after start (model only)'
    )


if __name__ == '__main__':
    main()
