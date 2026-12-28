# ML-KEM-1024 Unified Engine & Security Wrapper Interface

Verified **NIST FIPS 203 ML-KEM-1024** (`K=4, d_u=11, d_v=5`, CNSA 2.0 / NIST Level 5) unified BRAM hardware engine (`mlkem_unified_core`) and system security wrapper (`mlkem_secure_wrapper`).

- **Simulation:** 10/10 Vivado 2025.2 XSim testbenches PASS, OpenSSL 3.5.4 byte-exact cross-verification PASS, ACVP conformance PASS.
- **FPGA Post-Route (Basys 3 `xc7a35tcpg236-1`):** `12,428 LUTs (59.75%)`, `2,222 FFs (5.34%)`, `5.0 BRAMs (10.0%)`, `9 DSP48E1 (10.0%)`, `0.135 W`, `~35.6 MHz` Fmax (unpipelined 3-DSP Barrett critical path).
- **Hybrid Integration:** Coupled directly to [`AES-256-GCM`](../../AES-256-GCM) inside [`PQC_Hybrid_CNSA2`](../../PQC_Hybrid_CNSA2) over an isolated internal 256-bit secret key channel (`14,780 LUTs / 71.06%` on Basys 3).

> Note: No independent side-channel (DPA/EM) certification or onboard physical TRNG is claimed; production deployment requires connecting a validated DRBG/TRNG to `mlkem_secure_wrapper`'s `rng_*` port (`TEST_DETERMINISTIC=0`).

## 1. Core Interface (`mlkem_unified_core`)

Top: `mlkem_unified_core` (`IMPL=1`, Barrett reduction). Accepts `start` only when `start_ready=1` and latches `operation` on that rising edge.

| `operation` | Mode | Input Stream | Bytes In | Output Stream | Bytes Out | Verified Latency (XSim) |
|---|---|---|---:|---|---:|---:|
| `0` | KeyGen | `d \|\| z` | 64 | `ek \|\| dk` | 4,736 (`1568 + 3168`) | 96,372 cycles |
| `1` | Encaps | `ek \|\| m` | 1,600 (`1568 + 32`) | `ss \|\| ct` | 1,600 (`32 + 1568`) | 105,880 cycles |
| `2` | Decaps | `dk \|\| ct` | 4,736 (`3168 + 1568`) | `ss` | 32 | 140,229 cycles (valid & altered equal) |
| `3` | Invalid | — | 0 | none | 0 | Error after wipe |

- All transfers occur on rising edge with `valid && ready`. `in_last` must assert only on the exact final accepted input byte; early or missing `in_last` enters error + full wipe.
- `done` / `error` are single-cycle terminal pulses asserted **after** parent and leaf memory wipe completes.
- Decaps implicit rejection executes the full 1,568-byte ciphertext comparison and 32-byte constant-schedule selection with identical cycle count (`140,229` cycles) for valid and altered ciphertexts; no mismatch flag is exposed.

## 2. Security Wrapper Interface (`mlkem_secure_wrapper`)

Recommended integration top for system/hybrid designs (used by `PQC_Hybrid_CNSA2`):

- **Physical Channel Separation:** Routes public outputs (`ek`, `ct`) to `pub_out_*` and secret material (`dk`, `ss`) exclusively to `sec_out_*` so shared secrets never touch public I/O buses.
- **Production Entropy Port (`TEST_DETERMINISTIC=0`):** Acquires `d || z` (KeyGen) or `m` (Encaps) directly from `rng_valid / rng_ready / rng_data / rng_fault` and immediately aborts + wipes on `rng_fault`.
- **Ingress Watchdog (`LOAD_TIMEOUT`):** Auto-aborts and triggers full zeroization if an input stream stalls past the configured cycle limit.

## 3. Physical Organization (Synchronous TDP BRAM)

One physical instance each of `keccak_sponge`, `mlkem_sampler`, `ntt_core`, `ntt_dot_core`, `mlkem_codec`, plus `mlkem_unified_rom` (**392 instructions**: 120 KeyGen, 125 Encaps, 147 Decaps).

All large memories use synchronous True Dual-Port BRAM (`rtl/dp_bram_sync.v`, Vivado UG901 `WRITE_FIRST`):
- `bytes_ram`: `8192 × 8-bit` (2× `RAMB36E1`)
- `polys_ram`: `2048 × 24-bit` even/odd coefficient pairs (1× `RAMB36E1` + 1× `RAMB18E1`)
- `ntt_core/ram`: `256 × 12-bit` (1× `RAMB18E1`)
- `ntt_dot_core/ram`: `256 × 12-bit` (1× `RAMB18E1`)
- Parallel zeroization scrubs parent RAMs and all leaf BRAMs/registers (`RESET_SCRUB=1`) before signaling `done`/`error` and re-enabling `start_ready`.

## 4. Verification

Run the full regression suite (C arithmetic checks, Python ML-KEM-1024 model, ACVP, live OpenSSL 3.5.4 oracle, and all 10 Vivado XSim RTL testbenches including `tb_unified` and `tb_secure_wrapper`):

```bash
python scripts/run_checks.py --require-rtl --require-oracle
```
