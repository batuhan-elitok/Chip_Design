#!/usr/bin/env python3
"""Run end-to-end PQC Hybrid CNSA 2.0 (ML-KEM-1024 + AES-256-GCM) verification in Vivado XSim."""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHIP_ROOT = ROOT.parent
os.chdir(ROOT)
BUILD = ROOT / 'build'


def find_xsim():
    candidates = [os.environ.get('VIVADO_BIN', ''), r'C:\AMDDesignTools\2025.2\Vivado\bin']
    ext = '.bat' if os.name == 'nt' else ''
    for base in candidates:
        if base and all((Path(base) / (t + ext)).exists() for t in ('xvlog', 'xelab', 'xsim')):
            return tuple(str(Path(base) / (t + ext)) for t in ('xvlog', 'xelab', 'xsim'))
    if all(shutil.which(x) for x in ('xvlog', 'xelab', 'xsim')):
        return tuple(shutil.which(x) for x in ('xvlog', 'xelab', 'xsim'))
    return None


def run(cmd):
    print('+', ' '.join(map(str, cmd)), flush=True)
    subprocess.run(list(map(str, cmd)), check=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--require-rtl', action='store_true')
    ap.add_argument('--rtl-only', action='store_true')
    a = ap.parse_args()

    if not a.rtl_only:
        run([sys.executable, 'scripts/gen_hybrid_vectors.py'])

    xsim_tools = find_xsim()
    if not xsim_tools:
        if a.require_rtl:
            print('ERROR: Vivado XSim not found.', file=sys.stderr)
            return 2
        print('SKIP RTL: Vivado XSim not found.')
        return 0

    xvlog, xelab, xsim = xsim_tools
    xdir = BUILD / 'xsim'
    xdir.mkdir(parents=True, exist_ok=True)

    rtl = (
        sorted(str(p) for p in (CHIP_ROOT / 'PolyCrypto' / 'rtl').glob('*.v')) +
        sorted(str(p) for p in (CHIP_ROOT / 'AES-256-GCM' / 'rtl').glob('*.v')) +
        sorted(str(p) for p in (ROOT / 'rtl').glob('*.v')) +
        sorted(str(p) for p in (ROOT / 'rtl' / 'fpga').glob('*.v'))
    )
    benches = [
        ('tb_pqc_cnsa2_hybrid', str(ROOT / 'tb' / 'tb_pqc_cnsa2_hybrid.sv'), 'PASS tb_pqc_cnsa2_hybrid:'),
        ('tb_pqc_hybrid_uart',  str(ROOT / 'tb' / 'tb_pqc_hybrid_uart.sv'),  'PASS tb_pqc_hybrid_uart:'),
    ]

    run([xvlog, '--sv', '-log', str(xdir / 'xvlog.log'), *rtl, *(b[1] for b in benches)])
    for top, _, pass_marker in benches:
        snap = f'{top}_snap'
        run([xelab, top, '-s', snap, '-log', str(xdir / f'xelab_{top}.log')])
        xlog = xdir / f'xsim_{top}.log'
        run([xsim, snap, '-runall', '-log', str(xlog)])
        txt = xlog.read_text(encoding='utf-8', errors='replace')
        if any(m in txt for m in ('Fatal:', 'ERROR:', 'FAIL')) or pass_marker not in txt:
            print(f'XSIM FAILURE DETECTED in {top} (see {xlog})', file=sys.stderr)
            return 1

    print('ALL PQC HYBRID CNSA 2.0 CHECKS PASSED (CORE + BASYS 3 UART).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
