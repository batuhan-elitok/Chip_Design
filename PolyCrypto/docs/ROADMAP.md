# PolyCrypto Roadmap

| Sürüm | Kapsam | Durum |
|---|---|---|
| v0.1–v0.7 | Modular arithmetic, NTT/INTT, SHA3/SHAKE, sampling, packing, compression | PASS (Model + RTL) |
| v0.8a–v0.8d2 | Initial ML-KEM-768 reference, unified controller prototype & audit hardening | Completed (Archived milestones) |
| v0.9 | **Pure ML-KEM-1024 (FIPS 203 / CNSA 2.0)** upgrade, synchronous TDP BRAM migration (`dp_bram_sync.v`), `mlkem_secure_wrapper.v`, 10/10 Vivado XSim & OpenSSL 3.5.4 oracle | **PASS / Verified** |
| v1.0 | Initial Basys 3 Post-Route closure & **PQC Hybrid CNSA 2.0** integration (`ML-KEM-1024 + AES-256-GCM` in `../PQC_Hybrid_CNSA2`) | **PASS / Verified** |
| v1.1 | **100 MHz Artix-7 Timing Closure + Apache-2.0 + Unified 5-Core Hardware CI** — 4-stage `residue_mul_pipe`, 64-bit lane Keccak, pipelined Codec, registered ROM & ADD/SUB (`10,942 LUTs @ 103.5 MHz`; Hybrid `13,316 LUTs @ 102.7 MHz` on Basys 3) + live [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) | **PASS / Verified** |
| v1.2 (Next) | Physical Basys 3 UART hybrid demo (PC Python client ↔ FPGA `PQC_Hybrid_CNSA2`) & validated external TRNG integration | Planned |
| v2.0+ | ML-DSA (FIPS 204 / Dilithium) signatures, shared lattice arithmetic, independent side-channel (TVLA/DPA) evaluation | Long-term |

## Verified Baseline Summary (v1.1)

- **Parameter Set:** NIST FIPS 203 **ML-KEM-1024** (`K=4, d_u=11, d_v=5`, CNSA 2.0 / AES-256 security level).
- **RTL & Oracle Verification:** `python scripts/run_checks.py --require-rtl --require-oracle` passes 83.5M+ C arithmetic checks, OpenSSL 3.5.4 live `ML-KEM-1024` oracle, ACVP conformance, 10/10 Vivado 2025.2 XSim testbenches (`KeyGen: 140,012`, `Encaps: 167,445`, `Decaps: 228,824` equal-cycle valid/altered), and live GitHub Actions CI (`Verilator` + `Icarus Verilog`).
- **Basys 3 Post-Route (`xc7a35tcpg236-1`, 100.0 MHz closed):**
  - `mlkem_unified_core`: `10,942 / 20,800 LUTs (52.61%)`, `2,487 FFs (5.98%)`, `5.0 BRAMs (10%)`, `9 DSP48E1 (10%)`, `0.264 W`, `WNS +0.336 ns` (~`103.5 MHz` Fmax).
  - Combined `PQC_Hybrid_CNSA2` (`mlkem_secure_wrapper + aes256_gcm_top`): `13,316 / 20,800 LUTs (64.02%)`, `5,555 FFs (13.35%)`, `9.5 BRAMs (19%)`, `9 DSP48E1 (10%)`, `0.258 W`, `WNS +0.266 ns` (~`102.7 MHz` Fmax).
- **Security Wrapper:** Physical `pub_out_*` vs `sec_out_*` separation, `rng_valid/ready/data/fault` entropy interface (`TEST_DETERMINISTIC=0`), `LOAD_TIMEOUT` watchdog, and parallel parent+leaf zeroization.

## Next Engineering Priorities (v1.2+)

1. **Physical Board Demo & TRNG Integration:** Attach a board-level UART/AXI wrapper and validated entropy source on Basys 3 hardware for live PC-to-FPGA CNSA 2.0 messaging.
2. **ML-DSA (FIPS 204) Extension:** Reuse the pipelined NTT, Keccak, and BRAM datapath architecture toward a full CNSA 2.0 suite (KEM + Digital Signatures + AEAD).
3. **Independent Security Assessment:** Conduct physical power/EM side-channel (TVLA) evaluation before making any production hardening claims.
