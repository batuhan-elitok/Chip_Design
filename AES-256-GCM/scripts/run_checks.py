#!/usr/bin/env python3
"""Run AES-256-GCM Python/NIST/OpenSSL 3.5+ verification and Vivado XSim RTL regressions."""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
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
    ap.add_argument('--require-oracle', action='store_true')
    ap.add_argument('--rtl-only', action='store_true')
    ap.add_argument('--bench', choices=('tb_aes256_core', 'tb_aes256_gcm'))
    a = ap.parse_args()

    if not a.rtl_only:
        run([sys.executable, 'model/aes256_gcm_ref.py', *(['--require-oracle'] if a.require_oracle else [])])
        run([sys.executable, 'scripts/gen_vectors.py'])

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
    rtl = sorted(str(p.relative_to(ROOT)) for p in (ROOT / 'rtl').glob('*.v'))
    tops = [a.bench] if a.bench else ['tb_aes256_core', 'tb_aes256_gcm']
    tbs = [f'tb/{t}.sv' for t in tops]

    run([xvlog, '--sv', '-log', str(xdir / 'xvlog.log'), *rtl, *tbs])
    for top in tops:
        snap = f'{top}_snap'
        run([xelab, top, '-s', snap, '-log', str(xdir / f'xelab_{top}.log')])
        xlog = xdir / f'xsim_{top}.log'
        run([xsim, snap, '-runall', '-log', str(xlog)])
        txt = xlog.read_text(encoding='utf-8', errors='replace')
        if any(m in txt for m in ('Fatal:', 'ERROR:', 'FAIL')) or f'PASS {top}:' not in txt:
            print(f'XSIM FAILURE DETECTED in {top} (see {xlog})', file=sys.stderr)
            return 1

    print('ALL AES-256-GCM CHECKS PASSED.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
