"""Reproduce ML-KEM-1024 model checks and actual HDL simulations (Icarus Verilog or Vivado XSim)."""
import argparse, shutil, subprocess, sys, os
from pathlib import Path

P = Path(__file__).resolve().parents[1]
os.chdir(P)
B = P / 'build'
B.mkdir(exist_ok=True)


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
    ap.add_argument('--bench', help='Run only a single named testbench (e.g. tb_unified)')
    a = ap.parse_args()

    xsim_tools = find_xsim()
    has_icarus = bool(shutil.which('iverilog') and shutil.which('vvp'))
    if a.require_rtl and not (has_icarus or xsim_tools):
        print('BLOCKED RTL preflight: no Icarus Verilog/vvp or Xilinx XSim found.')
        raise SystemExit(2)

    if not a.rtl_only:
        cc = shutil.which('gcc') or shutil.which('clang')
        if cc:
            exe = B / ('exhaustive.exe' if os.name == 'nt' else 'exhaustive')
            run([cc, '-O3', '-Wall', '-Wextra', '-Werror', 'tests/exhaustive.c', '-o', exe])
            run([exe])
        else:
            print('SKIP C exhaustive: GCC/Clang missing')
            if a.require_rtl:
                raise SystemExit(2)
        run([sys.executable, 'tests/test_ntt.py'])
        run([sys.executable, 'scripts/gen_vectors.py'])
        run([sys.executable, 'scripts/gen_keccak_round.py', '--check'])
        run([sys.executable, 'tests/test_v06.py'])
        run([sys.executable, 'tests/test_v07.py'])
        run([sys.executable, 'tests/test_openssl_baseline.py'])
        run([sys.executable, 'tests/test_dot.py'])
        run([sys.executable, 'scripts/gen_unified_rom.py', '--check'])
        run([sys.executable, 'tests/test_unified_structure.py'])
        run([sys.executable, 'tests/test_unified.py', *(['--require-oracle'] if a.require_oracle else [])])
        run([sys.executable, 'tests/test_acvp_mlkem1024.py'])
        run([sys.executable, 'tests/test_review_v08d2.py'])

    tops = ['tb_mod_arith', 'tb_residue', 'tb_ntt', 'tb_poly', 'tb_keccak', 'tb_sampler', 'tb_codec', 'tb_dot', 'tb_unified', 'tb_secure_wrapper', 'tb_mlkem_axi', 'tb_axis_dma_adapter']
    tb = [f'tb/{t}.sv' for t in tops]
    if a.bench:
        assert a.bench in tops, f'unknown bench {a.bench}'
        idx = tops.index(a.bench)
        tops, tb = [tops[idx]], [tb[idx]]
    rtl = sorted(str(p.relative_to(P)) for p in (P / 'rtl').glob('*.v'))

    if xsim_tools:
        xvlog, xelab, xsim = xsim_tools
        xdir = B / 'xsim'
        xdir.mkdir(exist_ok=True)
        run([xvlog, '--sv', '-log', str(xdir / 'xvlog.log'), *rtl, *tb])
        for top in tops:
            snap = top + '_snap'
            run([xelab, top, '-s', snap, '-log', str(xdir / f'xelab_{top}.log')])
            xlog = xdir / f'xsim_{top}.log'
            run([xsim, snap, '-runall', '-log', str(xlog)])
            log_txt = xlog.read_text(encoding='utf-8', errors='replace')
            if 'Fatal:' in log_txt or 'ERROR:' in log_txt or 'FAIL' in log_txt:
                print(f'XSIM FAILURE DETECTED in {top} (see {xlog})', flush=True)
                raise SystemExit(1)
    elif has_icarus:
        for top, src in zip(tops, tb):
            exe = B / (top + '.vvp')
            run(['iverilog', '-g2012', '-Wall', '-s', top, '-o', exe, *rtl, src])
            run(['vvp', exe])
    else:
        print('SKIP RTL: no Icarus Verilog or Xilinx XSim found.')
        if a.require_rtl:
            raise SystemExit(2)
    print('ALL REQUESTED ML-KEM-1024 CHECKS PASSED.')


if __name__ == '__main__':
    main()
