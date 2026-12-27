"""Text-level structural checks for ML-KEM-1024 unified core; do not substitute for HDL elaboration/synthesis."""
import sys, re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'model'))
from unified_schedule import INPUT, OUTPUT, BASE, MEM_BYTES, load_roms

s = (ROOT / 'rtl/mlkem_unified_core.v').read_text(encoding='utf-8')
for mod, inst in [
    ('mlkem_unified_rom', 'rom'),
    ('dp_bram_sync', 'bytes_ram'),
    ('dp_bram_sync', 'polys_ram'),
    ('keccak_sponge', 'sponge'),
    ('mlkem_sampler', 'sampler'),
    ('ntt_core', 'ntt'),
    ('ntt_dot_core', 'dot'),
    ('mlkem_codec', 'codec'),
]:
    assert len(re.findall(r'\b' + mod + r'\s*(?:#\([^\n]*?\)\s*)?' + inst + r'\s*\(', s)) == 1, mod
for mod in ('mlkem_keygen_core', 'mlkem_encaps_core', 'mlkem_decaps_core', 'mlkem_seed_sampler', 'poly_mul_core'):
    assert not re.search(r'\b' + mod + r'\b', s), mod
for signal, expected in [
    ('input_final', tuple(x - 1 for x in INPUT)),
    ('output_final', tuple(x - 1 for x in OUTPUT)),
    ('output_base', BASE),
]:
    m = re.search(r'wire \[12:0\] ' + signal + r'=([^;]+);', s)
    assert m and tuple(map(int, re.findall(r"13'd(\d+)", m[1]))) == expected, signal
assert 'mlkem_unified_rom rom(active_operation,pc,instr);' in s
assert re.search(r'if\s*\(in_last!=\(sent==input_final\)\)', s)
for job, program in enumerate(load_roms()):
    assert all(1 <= op <= 13 for op, *_ in program)
    assert program[-1][0] == 9 and sum(x[0] == 9 for x in program) == 1
    assert BASE[job] + OUTPUT[job] <= MEM_BYTES
print('PASS textual structure: ML-KEM-1024 unified ROM, five datapath blocks, three matching frame layouts')
