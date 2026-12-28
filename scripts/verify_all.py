#!/usr/bin/env python3
"""Unified single-command verification runner across all 6 Hardware Cryptography cores.

Supports both AMD Vivado XSim (Windows/Linux) and Icarus Verilog (Linux/CI).

Usage:
  python scripts/verify_all.py
  python scripts/verify_all.py --require-oracle
  python scripts/verify_all.py --core ml-dsa-87 --core chacha20-poly1305
"""

import argparse
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def find_xsim():
    candidates = [os.environ.get("VIVADO_BIN", ""), r"C:\AMDDesignTools\2025.2\Vivado\bin"]
    ext = ".bat" if os.name == "nt" else ""
    for base in candidates:
        if base and all((Path(base) / (t + ext)).exists() for t in ("xvlog", "xelab", "xsim")):
            return tuple(str(Path(base) / (t + ext)) for t in ("xvlog", "xelab", "xsim"))
    if all(shutil.which(t) for t in ("xvlog", "xelab", "xsim")):
        return tuple(shutil.which(t) for t in ("xvlog", "xelab", "xsim"))
    return None


def run_step(cmd, cwd):
    print("+", " ".join(map(str, cmd)), f"[cwd={Path(cwd).name}]", flush=True)
    subprocess.run(list(map(str, cmd)), cwd=cwd, check=True)


def run_sim_benches(cwd, rtl_files, tb_specs, xsim_tools, has_icarus):
    """Run SystemVerilog testbenches using XSim or Icarus Verilog."""
    bdir = Path(cwd) / "build" / "verify_all"
    bdir.mkdir(parents=True, exist_ok=True)
    if xsim_tools:
        xvlog, xelab, xsim = xsim_tools
        xdir = bdir / "xsim"
        xdir.mkdir(exist_ok=True)
        tb_files = [src for _, src in tb_specs]
        run_step([xvlog, "--sv", "-log", str(xdir / "xvlog.log"), *rtl_files, *tb_files], cwd)
        for top, _ in tb_specs:
            snap = top + "_snap"
            run_step([xelab, top, "-s", snap, "-log", str(xdir / f"xelab_{top}.log")], cwd)
            xlog = xdir / f"xsim_{top}.log"
            run_step([xsim, snap, "-runall", "-log", str(xlog)], cwd)
            txt = xlog.read_text(encoding="utf-8", errors="replace")
            if "Fatal:" in txt or "ERROR:" in txt or f"PASS {top}:" not in txt:
                raise RuntimeError(f"XSim failure in {top} (see {xlog})")
    elif has_icarus:
        for top, src in tb_specs:
            vvp_out = bdir / f"{top}.vvp"
            run_step(["iverilog", "-g2012", "-Wall", "-s", top, "-o", str(vvp_out), *rtl_files, src], cwd)
            res = subprocess.run(["vvp", str(vvp_out)], cwd=cwd, capture_output=True, text=True, check=True)
            print(res.stdout, end="", flush=True)
            if res.stderr:
                print(res.stderr, end="", file=sys.stderr, flush=True)
            if "FAIL" in res.stdout or f"PASS {top}:" not in res.stdout:
                raise RuntimeError(f"Icarus failure in {top}")
    else:
        raise RuntimeError("No RTL simulator found (neither Vivado XSim nor Icarus Verilog).")


def verify_polycrypto(require_oracle, xsim_tools, has_icarus):
    d = ROOT / "PolyCrypto"
    cmd = [sys.executable, "scripts/run_checks.py", "--require-rtl"]
    if require_oracle:
        cmd.append("--require-oracle")
    run_step(cmd, d)


def verify_mldsa87(require_oracle, xsim_tools, has_icarus):
    d = ROOT / "ML_DSA_87"
    cmd = [sys.executable, "scripts/run_checks.py", "--require-rtl"]
    if require_oracle:
        cmd.append("--require-oracle")
    run_step(cmd, d)


def verify_aes256_gcm(require_oracle, xsim_tools, has_icarus):
    d = ROOT / "AES-256-GCM"
    cmd = [sys.executable, "model/aes256_gcm_ref.py"]
    if require_oracle:
        cmd.append("--require-oracle")
    run_step(cmd, d)
    run_step([sys.executable, "scripts/gen_vectors.py"], d)
    rtl = sorted(str(p.relative_to(d)) for p in (d / "rtl").glob("*.v"))
    run_sim_benches(
        d,
        rtl,
        [("tb_aes256_core", "tb/tb_aes256_core.sv"), ("tb_aes256_gcm", "tb/tb_aes256_gcm.sv")],
        xsim_tools,
        has_icarus,
    )


def verify_pqc_hybrid(require_oracle, xsim_tools, has_icarus):
    d = ROOT / "PQC_Hybrid_CNSA2"
    run_step([sys.executable, "scripts/gen_hybrid_vectors.py"], d)
    rtl_poly = sorted(str(Path("..") / "PolyCrypto" / "rtl" / p.name) for p in (ROOT / "PolyCrypto" / "rtl").glob("*.v"))
    rtl_aes = sorted(str(Path("..") / "AES-256-GCM" / "rtl" / p.name) for p in (ROOT / "AES-256-GCM" / "rtl").glob("*.v"))
    rtl_hyb = sorted(str(p.relative_to(d)) for p in (d / "rtl").rglob("*.v"))
    run_sim_benches(
        d,
        rtl_poly + rtl_aes + rtl_hyb,
        [("tb_pqc_cnsa2_hybrid", "tb/tb_pqc_cnsa2_hybrid.sv"), ("tb_pqc_hybrid_uart", "tb/tb_pqc_hybrid_uart.sv")],
        xsim_tools,
        has_icarus,
    )


def verify_aes128(require_oracle, xsim_tools, has_icarus):
    d = ROOT / "AES-128-Pipelined-Hardware-Accelerator"
    run_step([sys.executable, "scripts/check_model.py"], d)
    run_step([sys.executable, "scripts/run_tests.py"], d)


def verify_chacha20(require_oracle, xsim_tools, has_icarus):
    d = ROOT / "ChaCha20_Poly1305"
    run_step([sys.executable, "scripts/golden_model.py"], d)
    run_step([sys.executable, "scripts/run_rtl_tests.py"], d)


def verify_c_hal(require_oracle, xsim_tools, has_icarus):
    cc = shutil.which("gcc") or shutil.which("clang")
    if not cc:
        raise RuntimeError("No C compiler (gcc/clang) found for C11 HAL test")
    bdir = ROOT / "software" / "build"
    bdir.mkdir(parents=True, exist_ok=True)
    exe = bdir / ("test_pqc_axi_hal.exe" if os.name == "nt" else "test_pqc_axi_hal")
    run_step([cc, "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-Wpedantic", "software/tests/test_pqc_axi_hal.c", "-o", str(exe)], ROOT)
    run_step([str(exe)], ROOT)


CORES = {
    "polycrypto": ("PolyCrypto (ML-KEM-1024)", verify_polycrypto),
    "ml-dsa-87": ("ML-DSA-87 (FIPS 204)", verify_mldsa87),
    "aes256-gcm": ("AES-256-GCM", verify_aes256_gcm),
    "pqc-hybrid-cnsa2": ("PQC Hybrid CNSA 2.0", verify_pqc_hybrid),
    "aes128-pipelined": ("AES-128 Pipelined", verify_aes128),
    "chacha20-poly1305": ("ChaCha20-Poly1305", verify_chacha20),
    "c-hal": ("PQC AXI C11 HAL", verify_c_hal),
}


def main():
    ap = argparse.ArgumentParser(description="Verify all Hardware Cryptography cores.")
    ap.add_argument("--core", action="append", choices=list(CORES.keys()), help="Run specific core(s)")
    ap.add_argument("--require-oracle", action="store_true", help="Fail if OpenSSL 3.5+ oracle is missing")
    args = ap.parse_args()

    xsim_tools = find_xsim()
    has_icarus = bool(shutil.which("iverilog") and shutil.which("vvp"))
    sim_name = "Vivado XSim" if xsim_tools else ("Icarus Verilog" if has_icarus else "NONE")
    print(f"=== Hardware Cryptography Unified Verifier (Simulator: {sim_name}) ===", flush=True)

    selected = args.core or list(CORES.keys())
    results = []
    failed = False

    for key in selected:
        label, fn = CORES[key]
        t0 = time.perf_counter()
        print(f"\n>>> [{key}] {label}", flush=True)
        try:
            fn(args.require_oracle, xsim_tools, has_icarus)
            dt = time.perf_counter() - t0
            results.append((label, "PASS", dt))
        except Exception as exc:
            dt = time.perf_counter() - t0
            results.append((label, f"FAIL ({exc})", dt))
            failed = True

    print("\n================ VERIFICATION SUMMARY ================")
    for label, status, dt in results:
        print(f"  {label:<28s}  {status:<10s}  ({dt:6.1f}s)")
    print("======================================================")
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
