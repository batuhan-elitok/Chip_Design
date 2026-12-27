# PolyCrypto — Post-Quantum ML-KEM-1024 Hardware (FIPS 203 / CNSA 2.0)

**v0.9-mlkem1024 — Unified ML-KEM-1024 BRAM hardware core + security wrapper, verified on Vivado 2025.2 XSim, OpenSSL 3.5.4, and Basys 3 (`xc7a35tcpg236-1`) post-route.**

## Architecture Highlights
- **Standard:** NIST FIPS 203 **ML-KEM-1024** ($n=256, q=3329, k=4, \eta_1=\eta_2=2, d_u=11, d_v=5$, AES-256 / CNSA 2.0 security level).
- **Unified Core (`rtl/mlkem_unified_core.v`):** 392-instruction 60-bit microcode ROM (`rtl/mlkem_unified_rom.v`) sharing one Keccak sponge, one sampler, one NTT/INTT, one $K=4$ NTT dot-product engine, and one codec.
- **Synchronous True Dual-Port BRAM (`rtl/dp_bram_sync.v`):**
  - `bytes_ram`: 8192 × 8-bit TDP BRAM (2× RAMB36E1)
  - `polys_ram`: 2048 × 24-bit `{odd, even}` packed TDP BRAM (1× RAMB36E1 + 1× RAMB18E1)
  - `ntt_core/ram` & `ntt_dot_core/ram`: 256 × 12-bit TDP BRAM (2× RAMB18E1)
  - Parallel parent + leaf `RESET_SCRUB=1` zeroization after every transaction, abort, or reset.
- **Security Wrapper (`rtl/mlkem_secure_wrapper.v`):**
  - Physically separates public outputs (`ek`, `ct` → `pub_out_*`) from secret outputs (`dk`, `ss` → `sec_out_*`).
  - Production entropy port (`rng_valid/ready/data/fault` when `TEST_DETERMINISTIC=0`) and `LOAD_TIMEOUT` watchdog auto-abort/wipe.

## Measured Results (Vivado 2025.2, Basys 3 `xc7a35tcpg236-1`)

| Metric | Measured Post-Route Value | Basys 3 Capacity |
|---|---:|---:|
| Slice LUTs | **12,428** (12,300 logic + 128 DistRAM) | 20,800 (59.75%) |
| Slice Flip-Flops | **2,222** (0 latches) | 41,600 (5.34%) |
| Block RAM Tiles | **5.0** (3× RAMB36E1 + 4× RAMB18E1) | 50 (10.00%) |
| DSP48E1 | **9** | 90 (10.00%) |
| On-Chip Power | **0.135 W** (66 mW dynamic) | — |
| Measured Fmax (unpipelined 3-DSP Barrett) | **35.6 MHz** (`28.08 ns`, WHS `+0.155 ns`) | — |
| KeyGen / Encaps / Decaps Cycles (XSim) | **96,372 / 105,880 / 140,229** (equal-cycle implicit rejection) | — |

Full post-route report: [reports/fpga_basys3_mlkem1024_postroute.txt](reports/fpga_basys3_mlkem1024_postroute.txt).

## Reproduce All Checks (C + Python + OpenSSL 3.5+ + 10 XSim Testbenches)

```sh
python scripts/run_checks.py --require-rtl --require-oracle
```

Out-of-context synthesis + Place & Route on Basys 3:

```sh
vivado -mode batch -source scripts/synth_mlkem1024.tcl -tclargs xc7a35tcpg236-1 20.0
```
