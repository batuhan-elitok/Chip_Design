"""Reproduce ML-DSA-87 C exhaustive arithmetic, Python FIPS 204 / OpenSSL 3.5+ oracle, and RTL checks."""

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

P = Path(__file__).resolve().parents[1]
os.chdir(P)
B = P / "build"
B.mkdir(exist_ok=True)


def find_xsim():
    candidates = [os.environ.get("VIVADO_BIN", ""), r"C:\AMDDesignTools\2025.2\Vivado\bin"]
    ext = ".bat" if os.name == "nt" else ""
    for base in candidates:
        if base and all((Path(base) / (t + ext)).exists() for t in ("xvlog", "xelab", "xsim")):
            return tuple(str(Path(base) / (t + ext)) for t in ("xvlog", "xelab", "xsim"))
    if all(shutil.which(x) for x in ("xvlog", "xelab", "xsim")):
        return tuple(shutil.which(x) for x in ("xvlog", "xelab", "xsim"))
    return None


def find_gcc():
    candidates = [r"C:\mingw64\bin\gcc.EXE", shutil.which("gcc") or "", shutil.which("clang") or ""]
    for c in candidates:
        if c and Path(c).exists():
            return c
    return None


def run(cmd):
    print("+", " ".join(map(str, cmd)), flush=True)
    subprocess.run(list(map(str, cmd)), check=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--require-rtl", action="store_true")
    ap.add_argument("--require-oracle", action="store_true")
    ap.add_argument("--rtl-only", action="store_true")
    ap.add_argument("--bench", help="Run only a single named testbench")
    a = ap.parse_args()

    if not a.rtl_only:
        cc = find_gcc()
        if cc:
            exe = B / ("exhaustive_arith.exe" if os.name == "nt" else "exhaustive_arith")
            run([cc, "-O3", "-Wall", "-Wextra", "-Werror", "tests/exhaustive_arith.c", "-o", exe])
            run([exe])
        else:
            print("SKIP C exhaustive: GCC/Clang missing")
            if a.require_rtl:
                raise SystemExit(2)

        run([sys.executable, "scripts/gen_twiddle_rom.py", "--check"])
        run([sys.executable, "scripts/gen_unit_vectors.py"])
        run([sys.executable, "scripts/gen_e2e_vectors.py"])
        run([sys.executable, "tests/test_acvp_mldsa87.py"])
        run([sys.executable, "tests/test_openssl_oracle.py", *(["--require-oracle"] if a.require_oracle else [])])

    tb_dir = P / "tb"
    rtl_files = sorted(str(p.relative_to(P)) for p in (P / "rtl").rglob("*.v")) if (P / "rtl").exists() else []
    tb_files = sorted(tb_dir.glob("tb_*.sv")) if tb_dir.exists() else []

    if not rtl_files or not tb_files:
        if a.require_rtl:
            print("FAIL: --require-rtl set, but no RTL/TB files found.")
            raise SystemExit(2)
        print("ALL REQUESTED ML-DSA-87 PHASE 1 CHECKS PASSED.")
        return

    xsim_tools = find_xsim()
    has_icarus = bool(shutil.which("iverilog") and shutil.which("vvp"))
    if a.require_rtl and not (has_icarus or xsim_tools):
        print("BLOCKED RTL preflight: no Icarus Verilog/vvp or Xilinx XSim found.")
        raise SystemExit(2)

    tops = [p.stem for p in tb_files]
    srcs = [str(p.relative_to(P)) for p in tb_files]
    if a.bench:
        assert a.bench in tops, f"unknown bench {a.bench}"
        idx = tops.index(a.bench)
        tops, srcs = [tops[idx]], [srcs[idx]]

    if xsim_tools:
        xvlog, xelab, xsim = xsim_tools
        xdir = B / "xsim"
        xdir.mkdir(exist_ok=True)
        run([xvlog, "--sv", "-log", str(xdir / "xvlog.log"), *rtl_files, *srcs])
        for top in tops:
            snap = top + "_snap"
            run([xelab, top, "-s", snap, "-log", str(xdir / f"xelab_{top}.log")])
            xlog = xdir / f"xsim_{top}.log"
            run([xsim, snap, "-runall", "-log", str(xlog)])
            log_txt = xlog.read_text(encoding="utf-8", errors="replace")
            if "Fatal:" in log_txt or "ERROR:" in log_txt or "FAIL" in log_txt:
                print(f"XSIM FAILURE DETECTED in {top} (see {xlog})", flush=True)
                raise SystemExit(1)
    elif has_icarus:
        for top, src in zip(tops, srcs):
            exe = B / (top + ".vvp")
            run(["iverilog", "-g2012", "-Wall", "-s", top, "-o", exe, *rtl_files, src])
            print("+", f"vvp {exe}", flush=True)
            res = subprocess.run(["vvp", str(exe)], capture_output=True, text=True, check=True)
            print(res.stdout, end="", flush=True)
            if res.stderr:
                print(res.stderr, end="", file=sys.stderr, flush=True)
            if "FAIL" in res.stdout or f"PASS {top}:" not in res.stdout:
                print(f"ICARUS FAILURE DETECTED in {top}", flush=True)
                raise SystemExit(1)

    print("ALL REQUESTED ML-DSA-87 CHECKS PASSED.")


if __name__ == "__main__":
    main()
