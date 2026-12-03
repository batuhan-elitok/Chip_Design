#!/usr/bin/env python3
"""Compile and run self-checking RTL tests with Icarus Verilog (11+)."""
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build' / 'sim'

def main():
    if not all(shutil.which(x) for x in ('iverilog', 'vvp')):
        print('ERROR: install Icarus Verilog (iverilog and vvp on PATH).', file=sys.stderr)
        return 2
    BUILD.mkdir(parents=True, exist_ok=True)
    rtl = sorted((ROOT / 'rtl').glob('*.v'))
    cases = [('aes_axi_tb', 'default', []),
             ('aes_axi_tb', 'noise', ['-Paes_axi_tb.ENABLE_NOISE=1']),
             ('aes_axi_tb', 'ro_model', ['-Paes_axi_tb.ENABLE_NOISE=1', '-Paes_axi_tb.USE_RING_OSC=1']),
             ('aes_word_stream_tb', 'word_stream', [])]
    for top, name, params in cases:
        output = BUILD / (name + '.vvp')
        subprocess.run(['iverilog', '-g2012', '-Wall', '-s', top, *params,
                        '-o', str(output), *map(str,rtl), str(ROOT/'tb'/(top+'.sv'))], check=True, cwd=ROOT)
        result = subprocess.run(['vvp', str(output)], capture_output=True, text=True, timeout=180, cwd=ROOT)
        log = result.stdout + result.stderr
        (BUILD / (name+'.log')).write_text(log, encoding='utf-8')
        print(log, end='')
        if result.returncode or ('PASS '+top+':') not in log:
            raise RuntimeError('RTL regression failed: '+name)
    print('PASS all four RTL configurations')
    return 0

if __name__ == '__main__':
    sys.exit(main())
