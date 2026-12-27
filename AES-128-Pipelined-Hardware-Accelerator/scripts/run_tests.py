#!/usr/bin/env python3
"""Compile and run self-checking AES-128 RTL tests with Vivado XSim or Icarus Verilog."""
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build' / 'sim'


def find_xsim():
    candidates = [os.environ.get('VIVADO_BIN', ''), r'C:\AMDDesignTools\2025.2\Vivado\bin']
    ext = '.bat' if os.name == 'nt' else ''
    for base in candidates:
        if base and all((Path(base) / (tool + ext)).exists() for tool in ('xvlog', 'xelab', 'xsim')):
            return tuple(str(Path(base) / (tool + ext)) for tool in ('xvlog', 'xelab', 'xsim'))
    if all(shutil.which(tool) for tool in ('xvlog', 'xelab', 'xsim')):
        return tuple(shutil.which(tool) for tool in ('xvlog', 'xelab', 'xsim'))
    return None


def check_log(log_text, top, name):
    bad_markers = ('Fatal:', 'ERROR:', 'FAIL')
    for marker in bad_markers:
        if marker in log_text:
            raise RuntimeError(f'RTL regression failed ({name}): detected "{marker}" in simulator log')
    if ('PASS ' + top + ':') not in log_text:
        raise RuntimeError(f'RTL regression failed ({name}): missing "PASS {top}:" summary')


def _win_bat_cmdline(cmd):
    """Build a Windows CreateProcess command string quoting args with spaces or '=' for .bat wrappers."""
    parts = []
    for arg in cmd:
        s = str(arg)
        if any(c in s for c in (' ', '\t', '=', '&', '|', '^', ';')):
            parts.append('"' + s.replace('"', '\\"') + '"')
        else:
            parts.append(s)
    return ' '.join(parts)


def _run_cmd(cmd, **kwargs):
    if os.name == 'nt' and str(cmd[0]).lower().endswith('.bat'):
        return subprocess.run(_win_bat_cmdline(cmd), **kwargs)
    return subprocess.run(cmd, **kwargs)


def run_xsim(xsim_tools, rtl, cases):
    xvlog, xelab, xsim = xsim_tools
    xdir = BUILD / 'xsim'
    xdir.mkdir(parents=True, exist_ok=True)
    tbs = sorted((ROOT / 'tb').glob('*.sv'))
    compile_cmd = [xvlog, '--sv', '-log', str(xdir / 'xvlog.log'), *map(str, rtl), *map(str, tbs)]
    res = _run_cmd(compile_cmd, capture_output=True, text=True, cwd=xdir)
    if res.returncode != 0 or 'ERROR:' in (res.stdout + res.stderr):
        print(res.stdout + res.stderr, end='')
        raise RuntimeError('xvlog compilation failed')

    for top, name, params in cases:
        snap = f'{name}_snap'
        elab_cmd = [xelab, top, '-s', snap, '-log', str(xdir / f'xelab_{name}.log')]
        for k, v in params:
            elab_cmd += ['-generic_top', f'{k}={v}']
        res = _run_cmd(elab_cmd, capture_output=True, text=True, cwd=xdir)
        if res.returncode != 0 or 'ERROR:' in (res.stdout + res.stderr):
            print(res.stdout + res.stderr, end='')
            raise RuntimeError(f'xelab failed for {name}')

        xlog = xdir / f'xsim_{name}.log'
        sim_cmd = [xsim, snap, '-runall', '-log', str(xlog)]
        res = _run_cmd(sim_cmd, capture_output=True, text=True, timeout=300, cwd=xdir)
        log = xlog.read_text(encoding='utf-8', errors='replace') if xlog.exists() else (res.stdout + res.stderr)
        (BUILD / f'{name}.log').write_text(log, encoding='utf-8')
        print(f'=== XSim [{name}] ({top}) ===')
        for line in log.splitlines():
            if line.startswith('PASS ') or 'Fatal:' in line or 'ERROR:' in line or 'FAIL' in line:
                print(line)
        if res.returncode != 0:
            raise RuntimeError(f'xsim returned nonzero ({res.returncode}) for {name}')
        check_log(log, top, name)


def run_icarus(rtl, cases):
    BUILD.mkdir(parents=True, exist_ok=True)
    for top, name, params in cases:
        output = BUILD / (name + '.vvp')
        iv_params = [f'-P{top}.{k}={v}' for k, v in params]
        subprocess.run(
            ['iverilog', '-g2012', '-Wall', '-s', top, *iv_params,
             '-o', str(output), *map(str, rtl), str(ROOT / 'tb' / (top + '.sv'))],
            check=True, cwd=ROOT
        )
        result = subprocess.run(['vvp', str(output)], capture_output=True, text=True, timeout=180, cwd=ROOT)
        log = result.stdout + result.stderr
        (BUILD / (name + '.log')).write_text(log, encoding='utf-8')
        print(log, end='')
        if result.returncode != 0:
            raise RuntimeError(f'vvp returned nonzero ({result.returncode}) for {name}')
        check_log(log, top, name)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--sim', choices=('auto', 'xsim', 'icarus'), default='auto')
    args = ap.parse_args()

    xsim_tools = find_xsim()
    has_icarus = all(shutil.which(x) for x in ('iverilog', 'vvp'))

    rtl = sorted((ROOT / 'rtl').glob('*.v'))
    cases = [
        ('aes_axi_tb', 'default', []),
        ('aes_axi_tb', 'noise', [('ENABLE_NOISE', '1')]),
        ('aes_axi_tb', 'ro_model', [('ENABLE_NOISE', '1'), ('USE_RING_OSC', '1')]),
        ('aes_word_stream_tb', 'word_stream', []),
    ]

    if args.sim == 'xsim' or (args.sim == 'auto' and xsim_tools):
        if not xsim_tools:
            print('ERROR: Vivado XSim not found (set VIVADO_BIN or add to PATH).', file=sys.stderr)
            return 2
        run_xsim(xsim_tools, rtl, cases)
        print('PASS all four RTL configurations (Vivado XSim)')
        return 0
    if args.sim == 'icarus' or (args.sim == 'auto' and has_icarus):
        if not has_icarus:
            print('ERROR: Icarus Verilog (iverilog/vvp) not found on PATH.', file=sys.stderr)
            return 2
        run_icarus(rtl, cases)
        print('PASS all four RTL configurations (Icarus Verilog)')
        return 0

    print('ERROR: install Vivado XSim or Icarus Verilog (iverilog and vvp on PATH).', file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main())
