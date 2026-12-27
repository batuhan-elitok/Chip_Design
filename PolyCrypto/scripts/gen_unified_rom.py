"""Generate unified 60-bit ML-KEM-1024 microcode ROM (KeyGen, Encaps, Decaps).
Word format: op[59:56], mode[55:52], a[51:39], b[38:26], c[25:13], n[12:0].
All byte addresses fit in 13 bits (< 8192); all poly slots fit in 4 bits (0..14).
"""
from pathlib import Path
import argparse

ROOT = Path(__file__).resolve().parents[1]
OPS = {
    'COPY': 1, 'SET': 2, 'HASH': 3, 'SAMPLE': 4, 'NTT': 5, 'DOT': 6,
    'ADD': 7, 'ENCODE': 8, 'END': 9, 'DECODE': 10, 'SUB': 11,
    'COMPARE': 12, 'SELECT': 13,
}

K = 4
DU = 11
DV = 5


def _emit_list():
    p = []
    def emit(op, mode=0, a=0, b=0, c=0, n=0):
        assert 0 <= mode < 16 and all(0 <= x < 8192 for x in (a, b, c, n)), (op, mode, a, b, c, n)
        p.append((OPS[op], mode, a, b, c, n))
    return p, emit


def keygen_schedule():
    # Bytes: d||z=0:64; G=64:128; TMP=128:162; ek=192:1760; dk=1760:4928.
    # Polys: s=0..3, e=4..7, row=8..11, t=12.
    p, emit = _emit_list()
    EK, DK, TMP = 192, 1760, 128
    emit('COPY', a=0, b=TMP, n=32)
    emit('SET', a=TMP + 32, b=K)
    emit('HASH', 1, a=TMP, b=64, n=33)
    for i in range(2 * K):
        emit('COPY', a=96, b=TMP, n=32)
        emit('SET', a=TMP + 32, b=i)
        emit('SAMPLE', 1, a=TMP, b=i, n=33)
        emit('NTT', a=i, b=i)
    for i in range(K):
        for j in range(K):
            emit('COPY', a=64, b=TMP, n=32)
            emit('SET', a=TMP + 32, b=j)
            emit('SET', a=TMP + 33, b=i)
            emit('SAMPLE', 0, a=TMP, b=8 + j, n=34)
        emit('DOT', a=8, b=0, c=12)
        emit('ADD', a=12, b=4 + i, c=12)
        emit('ENCODE', 12, a=12, b=EK + 384 * i)
        emit('ENCODE', 12, a=i, b=DK + 384 * i)
    emit('COPY', a=64, b=EK + 1536, n=32)
    emit('COPY', a=EK, b=DK + 1536, n=1568)
    emit('HASH', 0, a=EK, b=DK + 3104, n=1568)
    emit('COPY', a=32, b=DK + 3136, n=32)
    emit('END')
    return p


def encaps_schedule():
    # Bytes: ek=0:1568; m=1568:1600; H=1600:1632; G=1632:1696; TMP=1696:1730;
    #        SS=1760:1792; CT=1792:3360 (u=4*352=1408, v=160).
    # Polys: t=0..3, y=4..7, row=8..11, acc=12, err=13, mu=14.
    p, emit = _emit_list()
    M, H, G, TMP, SS, CT = 1568, 1600, 1632, 1696, 1760, 1792

    def noise(nonce, slot):
        emit('COPY', a=G + 32, b=TMP, n=32)
        emit('SET', a=TMP + 32, b=nonce)
        emit('SAMPLE', 1, a=TMP, b=slot, n=33)

    for i in range(K):
        emit('DECODE', 12, a=384 * i, b=i)
    emit('HASH', 0, a=0, b=H, n=1568)
    emit('HASH', 1, a=M, b=G, n=64)
    for i in range(K):
        noise(i, 4 + i)
        emit('NTT', a=4 + i, b=4 + i)
    for i in range(K):
        for j in range(K):
            # A^T[i,j] = A[j,i] = SampleNTT(rho || i || j)
            emit('COPY', a=1536, b=TMP, n=32)
            emit('SET', a=TMP + 32, b=i)
            emit('SET', a=TMP + 33, b=j)
            emit('SAMPLE', 0, a=TMP, b=8 + j, n=34)
        emit('DOT', a=8, b=4, c=12)
        emit('NTT', 1, a=12, b=12)
        noise(K + i, 13)
        emit('ADD', a=12, b=13, c=12)
        emit('ENCODE', DU, a=12, b=CT + 352 * i, n=1)
    emit('DOT', a=0, b=4, c=12)
    emit('NTT', 1, a=12, b=12)
    noise(2 * K, 13)
    emit('ADD', a=12, b=13, c=12)
    emit('DECODE', 1, a=M, b=14, n=1)
    emit('ADD', a=12, b=14, c=12)
    emit('ENCODE', DV, a=12, b=CT + 1408, n=1)
    emit('COPY', a=G, b=SS, n=32)
    emit('END')
    return p


def decaps_schedule():
    # Bytes: s=0:1536, ek=1536:3104, h=3104:3136, z=3136:3168, ct=3168:4736.
    # BASE=4736: ek_copy=4736:6304, M=6304:6336, H=6336:6368, G=6368:6432,
    #            TMP=6432:6466, SS=6496:6528, CT2=6528:8096, FALLBACK=8096:8128.
    # Polys: t=0..3, s(then y)=4..7, u_hat(then row)=8..11, v/acc=12, dot/err=13, mu=14.
    p, emit = _emit_list()
    BASE = 4736
    M = BASE + 1568
    H = BASE + 1600
    G = BASE + 1632
    SS = BASE + 1760
    CT2 = BASE + 1792
    FALLBACK = 8096

    emit('HASH', 0, a=1536, b=H, n=1568)
    emit('COMPARE', 0, a=H, b=3104, n=32)
    emit('COPY', a=1536, b=BASE, n=1568)
    for i in range(K):
        emit('DECODE', 12, a=BASE + 384 * i, b=i)
    for i in range(K):
        emit('DECODE', 12, a=384 * i, b=4 + i, n=2)
    for i in range(K):
        emit('DECODE', DU, a=3168 + 352 * i, b=8 + i, n=1)
        emit('NTT', a=8 + i, b=8 + i)
    emit('DECODE', DV, a=4576, b=12, n=1)
    emit('DOT', a=4, b=8, c=13)
    emit('NTT', 1, a=13, b=13)
    emit('SUB', a=12, b=13, c=12)
    emit('ENCODE', 1, a=12, b=M, n=1)
    emit('HASH', 1, a=M, b=G, n=64)
    emit('HASH', 3, a=3136, b=FALLBACK, n=1600)

    enc = encaps_schedule()
    assert [x[0] for x in enc[:6]] == [10, 10, 10, 10, 3, 3] and enc[-1][0] == 9
    for op, mode, a, b, c, n in enc[6:-1]:
        if op in (1, 3):
            a += BASE
            b += BASE
        elif op in (2, 4, 10):
            a += BASE
        elif op == 8:
            b += BASE
        elif op not in (5, 6, 7):
            raise ValueError(op)
        p.append((op, mode, a, b, c, n))

    emit('COMPARE', 1, a=3168, b=CT2, n=1568)
    emit('SELECT', a=SS, b=FALLBACK, c=SS, n=32)
    emit('END')
    return p


def all_schedules():
    return [keygen_schedule(), encaps_schedule(), decaps_schedule()]


def render():
    lines = [
        '// Generated by scripts/gen_unified_rom.py; ML-KEM-1024 public microcode only.',
        '`timescale 1ns/1ps',
        'module mlkem_unified_rom(input wire [1:0] operation, input wire [7:0] pc, output reg [59:0] instr);',
        ' always @* begin',
        '  case({operation,pc})',
    ]
    for job, prog in enumerate(all_schedules()):
        assert len(prog) <= 256, (job, len(prog))
        for pc, (op, mode, a, b, c, n) in enumerate(prog):
            word = (op << 56) | (mode << 52) | (a << 39) | (b << 26) | (c << 13) | n
            lines.append(f"   10'd{job * 256 + pc}: instr=60'h{word:015x};")
    return '\n'.join(lines + ["   default: instr=60'd0;", '  endcase', ' end', 'endmodule', ''])


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    p = ROOT / 'rtl/mlkem_unified_rom.v'
    s = render()
    progs = all_schedules()
    counts = tuple(map(len, progs))
    if a.check:
        assert p.read_bytes() == s.encode('utf-8'), 'unified ROM out of sync'
        print(f'PASS unified ML-KEM-1024 ROM: {sum(counts)} instructions {counts}')
    else:
        p.write_bytes(s.encode('utf-8'))
        print(f'Generated unified ML-KEM-1024 ROM: {sum(counts)} instructions {counts}')
