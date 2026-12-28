"""Run all 11 ChaCha20-Poly1305 RTL testbenches on AMD Vivado XSim or Icarus Verilog."""

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

P = Path(__file__).resolve().parents[1]
os.chdir(P)
B = P / "build"
B.mkdir(exist_ok=True)

TESTBENCHES = [
    "tb_chacha_core",
    "tb_poly1305_core",
    "tb_aead_setup",
    "tb_aead_aad",
    "tb_aead_aad2",
    "tb_aead_text",
    "tb_aead_text_dec",
    "tb_aead_rfc",
    "tb_aead_verify",
    "tb_aead_throughput",
    "tb_aead_uart",
]

FAIL_RE = re.compile(r"(\[FAIL\]|FAIL:|ERROR:|ERROR\(S\)|FAILED|TIMEOUT)", re.IGNORECASE)


def find_xsim():
    candidates = [os.environ.get("VIVADO_BIN", ""), r"C:\AMDDesignTools\2025.2\Vivado\bin"]
    ext = ".bat" if os.name == "nt" else ""
    for base in candidates:
        if base and all((Path(base) / (t + ext)).exists() for t in ("xvlog", "xelab", "xsim")):
            return tuple(str(Path(base) / (t + ext)) for t in ("xvlog", "xelab", "xsim"))
    if all(shutil.which(x) for x in ("xvlog", "xelab", "xsim")):
        return tuple(shutil.which(x) for x in ("xvlog", "xelab", "xsim"))
    return None


def run(cmd):
    print("+", " ".join(map(str, cmd)), flush=True)
    subprocess.run(list(map(str, cmd)), check=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bench", help="Run a single named testbench")
    a = ap.parse_args()

    rtl_files = sorted(
        str(p.relative_to(P))
        for p in (P / "rtl").rglob("*.v")
        if p.name != "aead_basys3_top.v"
    )
    tops = [a.bench] if a.bench else list(TESTBENCHES)
    for t in tops:
        if t not in TESTBENCHES:
            raise SystemExit(f"Unknown testbench: {t}")

    xsim_tools = find_xsim()
    has_icarus = bool(shutil.which("iverilog") and shutil.which("vvp"))
    if not (has_icarus or xsim_tools):
        raise SystemExit("BLOCKED: neither Vivado XSim nor Icarus Verilog found.")

    passed = 0
    if xsim_tools:
        xvlog, xelab, xsim = xsim_tools
        xdir = B / "xsim"
        xdir.mkdir(exist_ok=True)
        sim_srcs = [f"sim/{t}.v" for t in tops]
        run([xvlog, "-log", str(xdir / "xvlog.log"), *rtl_files, *sim_srcs])
        for top in tops:
            snap = top + "_snap"
            run([xelab, top, "-s", snap, "-log", str(xdir / f"xelab_{top}.log")])
            xlog = xdir / f"xsim_{top}.log"
            run([xsim, snap, "-runall", "-log", str(xlog)])
            txt = xlog.read_text(encoding="utf-8", errors="replace")
            if FAIL_RE.search(txt):
                print(f"XSIM FAILURE in {top} (see {xlog})", flush=True)
                raise SystemExit(1)
            passed += 1
            print(f"PASS {top} (XSim)", flush=True)
    else:
        for top in tops:
            exe = B / f"{top}.vvp"
            run(["iverilog", "-g2005", "-Wall", "-s", top, "-o", str(exe), *rtl_files, f"sim/{top}.v"])
            res = subprocess.run(["vvp", str(exe)], capture_output=True, text=True, check=True)
            print(res.stdout, end="", flush=True)
            if res.stderr:
                print(res.stderr, end="", file=sys.stderr, flush=True)
            if FAIL_RE.search(res.stdout):
                print(f"ICARUS FAILURE in {top}", flush=True)
                raise SystemExit(1)
            passed += 1
            print(f"PASS {top} (Icarus)", flush=True)

    print(f"ALL CHACHA20-POLY1305 RTL CHECKS PASSED: {passed}/{len(tops)}")


if __name__ == "__main__":
    main()
