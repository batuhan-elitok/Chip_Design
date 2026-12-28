# Changelog

All notable changes to **Hardware Cryptography (FPGA & ASIC)** are documented in this file.

## [1.4.0] — 2026-12-29

### Added
- **Formal Security Verification (SymbiYosys `mode prove` + Z3):** Mathematical k-induction proofs for `PolyCrypto` (`formal/mlkem_wrapper.sby`) and `ML_DSA_87` (`formal/mldsa87_wrapper.sby`) verifying strict `pub_out`/`sec_out` mutual exclusion, zero-value gating, RNG fault blocking/lockout, zeroize-only fault clearing, and AXI4-Lite secret non-interference.
- **Standard AXI4-Lite + AXI4-Stream SoC Wrappers & 32-bit DMA Adapters:**
  - `PolyCrypto/rtl/mlkem_axi_wrapper.v` (`VERSION=0x02031024`) + `tb/tb_mlkem_axi.sv`
  - `ML_DSA_87/rtl/mldsa87_axi_wrapper.v` (`VERSION=0x02040087`) + `tb/tb_mldsa87_axi.sv`
  - `PolyCrypto/rtl/axis_dma_adapter.v` (`axis_dma_32to8` & `axis_dma_8to32` with `tkeep`/`tlast`) + `tb/tb_axis_dma_adapter.sv` (verified including non-aligned 4,627-byte ML-DSA-87 signatures with `tkeep=4'b0111`).
- **Bare-Metal C11 Hardware Abstraction Layer:** `software/include/pqc_axi_hal.h` + self-checking unit test `software/tests/test_pqc_axi_hal.c` (`gcc -std=c11 -Wall -Wextra -Werror -Wpedantic`).
- **Unified Local Verifier & 7-Job Strict CI:** Single-command `scripts/verify_all.py`, `ChaCha20_Poly1305/scripts/run_rtl_tests.py` (11/11 RTL tests in CI), strict Verilator lint (no `-Wno-fatal`) across all 6 cores, and a 7th CI job for SymbiYosys formal proofs + C11 HAL.
- **Repository Standards & Literature Benchmarks:** Peer-reviewed Artix-7 FPGA comparison tables with ATP (`LUT×ms`) metrics, `CITATION.cff`, `CONTRIBUTING.md`, and GitHub Issue/PR templates.

### Changed
- **ML-DSA-87 Production Entropy & 100 MHz Timing Closure:**
  - Switched `ML_DSA_87/rtl/fpga/mldsa87_uart_top.v` to production `TEST_DETERMINISTIC(0)` routing entropy strictly into `rng_*` with `ext_rng_fault` handling (`0xE1` status).
  - Pipelined the 18-level `mldsa_aux.v` norm-check path (0 extra cycles) and registered `mldsa_codec.v` `ST_HU_CAP_IDX`: Basys 3 Post-Route WNS improved from `+0.033 ns` to **`+0.418 ns`** (11,839 LUTs, 0.322 W, 0 DRC) and wrapper OOC WNS from `+0.045 ns` to **`+0.106 ns`** (11,597 LUTs, 0.290 W).
- Eliminated Verilator `BLKSEQ` warning in `PolyCrypto/rtl/mlkem_sampler.v`.

## [1.3.0] — 2026-12-28
- Added complete **NIST FIPS 204 `ML-DSA-87`** hardware core (`KeyGen`, rejection-loop `Sign`, `Verify`, parallel `Zeroize`, 2-DSP Solinas multiplier, 0-DSP `Decompose`, Pure+Internal modes, Basys 3 100 MHz USB-UART bitstream).
- Renamed repository from `Chip_Design` to `Hardware-Cryptography`.

## [1.2.0] — 2026-12-28
- Added Basys 3 live 115,200-baud USB-UART CNSA 2.0 hybrid demo (`pqc_hybrid_basys3_top.v`, `demo_uart_client.py`, DRC-clean 100 MHz `pqc_hybrid_basys3.bit`, 14/14 XSim PASS).

## [1.1.0] — 2026-12-28
- Closed 100.0 MHz Basys 3 Post-Route timing across `PolyCrypto` (ML-KEM-1024), `AES-256-GCM`, and `PQC_Hybrid_CNSA2`; switched license to Apache-2.0 with BSD-2-Clause `NOTICE` and bilingual `SECURITY.md`; activated unified GitHub Actions Hardware CI.

## [1.0.0] — 2026-12-27
- Initial verified release of `PolyCrypto`, `PQC_Hybrid_CNSA2`, `AES-256-GCM`, `AES-128-Pipelined-Hardware-Accelerator`, and `ChaCha20_Poly1305`.
