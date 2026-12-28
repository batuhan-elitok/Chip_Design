# PolyCrypto Roadmap

| Sürüm | Kapsam | Durum |
|---|---|---|
| v0.1–v0.7 | Modular arithmetic, NTT/INTT, SHA3/SHAKE, sampling, packing, compression | PASS (Model + RTL) |
| v0.8a–v0.8d2 | Initial ML-KEM-768 reference, unified controller prototype & audit hardening | Completed (Archived milestones) |
| v0.9 | **Pure ML-KEM-1024 (FIPS 203 / CNSA 2.0)** upgrade, synchronous TDP BRAM migration (`dp_bram_sync.v`), `mlkem_secure_wrapper.v`, 10/10 Vivado XSim & OpenSSL 3.5.4 oracle | **PASS / Verified** |
| v1.0 | **Basys 3 Post-Route Closure** (`12,428 LUTs`, `5 BRAM`, `9 DSP`) & **PQC Hybrid CNSA 2.0** integration (`ML-KEM-1024 + AES-256-GCM` in `../PQC_Hybrid_CNSA2`, `14,780 LUTs / 71.06%`) | **PASS / Verified** |
| v1.1 | **100 MHz Artix-7 Timing Closure** — 4-stage `residue_mul_pipe`, 64-bit lane Keccak, pipelined Codec, registered ROM & ADD/SUB (`10,942 LUTs @ 103.5 MHz`; Hybrid `13,316 LUTs @ 102.7 MHz` on Basys 3) | **PASS / Verified** |
| v1.2 (Next) | Activate unified root `.github/workflows/ci.yml` + physical Basys 3 UART hybrid demo | Planned |
| v2.0+ | ML-DSA (Dilithium) signatures, shared lattice arithmetic, physical board UART demo, side-channel hardening | Long-term |

## Verified Baseline Summary (v1.0)

- **Parameter Set:** NIST FIPS 203 **ML-KEM-1024** (`K=4, d_u=11, d_v=5`, CNSA 2.0 / AES-256 security level).
- **RTL & Oracle Verification:** `python scripts/run_checks.py --require-rtl --require-oracle` passes 83.5M+ C arithmetic checks, OpenSSL 3.5.4 live `ML-KEM-1024` oracle, ACVP conformance, and 10/10 Vivado 2025.2 XSim testbenches (`KeyGen: 140,012`, `Encaps: 167,445`, `Decaps: 228,824` equal-cycle valid/altered).
- **Basys 3 Post-Route (`xc7a35tcpg236-1`, 100.0 MHz closed):**
  - `mlkem_unified_core`: `10,942 / 20,800 LUTs (52.61%)`, `2,487 FFs (5.98%)`, `5.0 BRAMs (10%)`, `9 DSP48E1 (10%)`, `0.264 W`, `WNS +0.336 ns` (~`103.5 MHz` Fmax).
  - Combined `PQC_Hybrid_CNSA2` (`mlkem_secure_wrapper + aes256_gcm_top`): `13,316 / 20,800 LUTs (64.02%)`, `5,555 FFs (13.35%)`, `9.5 BRAMs (19%)`, `9 DSP48E1 (10%)`, `0.258 W`, `WNS +0.266 ns` (~`102.7 MHz` Fmax).
- **Security Wrapper:** Physical `pub_out_*` vs `sec_out_*` separation, `rng_valid/ready/data/fault` entropy interface (`TEST_DETERMINISTIC=0`), `LOAD_TIMEOUT` watchdog, and parallel parent+leaf zeroization.

## Next Engineering Priorities (v1.1+)

1. **Timing Optimization (100+ MHz Target):** Add 2–3 pipeline registers inside `residue_mul`'s 3-DSP Barrett chain and adjust NTT/dot schedules accordingly to close timing at 100 MHz on Artix-7.
2. **Root GitHub Actions CI:** Promote `docs/ci_workflow_template.yml` (along with `AES-256-GCM` and `PQC_Hybrid_CNSA2` templates) into a unified `.github/workflows/ci.yml` once `workflow` token scope is enabled.
3. **Physical Board Demo & TRNG Integration:** Attach a board-level UART/AXI wrapper and validated entropy source on Basys 3 hardware.
4. **Independent Security Assessment:** Conduct physical power/EM side-channel (TVLA) evaluation before making any production hardening claims.
