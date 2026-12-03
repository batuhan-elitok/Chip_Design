# Verification and release audit

## Changes made from the supplied project

| Finding | Revision | Verification status |
|---|---|---|
| New key could coincide with old-key readiness | Gate input on external key equality and expanded-key identity; update the lock only when drained | Legacy race reproduced in abstract model; corrected scenarios pass model |
| Clock constraint referenced `clk`, top port was `aclk` | Shared 10 ns `aclk` constraint | Static inspection / Tcl path test; Vivado timing pending |
| 391 scalar I/O bits exceeded the historical package pin limit | OOC IP build and new 72-bit word-stream integration top | Adapter model passes; physical implementation pending |
| XPR part differed from historical reports | Default target `xc7k70tfbv676-1`; optional part argument | Consistent scripts; resource fitting pending |
| Stale external IP and incremental DCP references | Recreate project from relative RTL paths with no external IP | Tcl path smoke test passed; real Vivado build pending |
| Misleading masked-module names and duplicated S-box tables | Rename round to `aes_round`; share synchronous ROM source between datapath and schedule | 256-entry table and 393 AES mathematical vectors pass |
| Ring oscillator enabled by default | Noise and RO opt-in; no default loop waiver | Optional RTL tests prepared; physical security unverified |
| Timer could confuse measurements for overlapping blocks | Removed unused standalone timer and its unconnected core outputs; latency checked by scoreboard | Model latency 20/22; RTL latency test pending |
| Old simulator logs and backups, inconsistent report claims | Removed generated/stale files, replaced docs and regression | Clean release archive; model output retained |

The 10-round / 20-stage fully pipelined datapath and FIFO-based buffering remain. The internal `aes_top` timer ports and old masked module names are intentionally not backward-compatible. The wide wrapper's functional port list is unchanged; the narrow adapter is new. The default noise setting and default FPGA part have been changed for reproducibility and safety, not to claim a validated target.

## Tests actually executed

| Check | Result |
|---|---|
| Independent GF(2^8) inverse/affine check of S-box ROM | 256/256 passed |
| Source-derived AES mathematical model against independent OpenSSL-backed vectors | 393/393 passed |
| Key schedule pipeline settling model | 21 edges, 22-cycle guard sufficient |
| Legacy immediate-rekey hazard in old readiness model | Reproduced |
| Directed cycle model (known vectors, full-rate, saturation, wraparound, stalls, rekey and reset) | 537 accepted; 525 checked; 12 intentionally reset-discarded |
| Sustained full-rate model | 128 consecutive accepted blocks; 22-cycle unstalled wrapper latency |
| Randomized cycle model, fixed seed | 100,000 cycles; 28,010 accepted; 26,754 checked; 1,256 reset-discarded; max occupancy 32 |
| 32-bit adapter model | 3 blocks / 12 words, rekey, output stalls, partial-frame reset and malformed tag gating passed |
| Python test-script syntax | Passed |
| Tcl syntax and source-path mock smoke test | Passed; not Vivado execution |

Reproduce the software checks with `python scripts/check_model.py`. The mathematical model extracts the ROM contents, ShiftRows order and Rcon sequence from RTL, and checks its AES computation against the embedded independent vectors. The control model implements the wrapper's state transitions in Python. It is **not** a Verilog event-driven simulator or a formal equivalence proof. It does not prove the RTL matches the model in every detail. The random-cycle model uses the validated AES model as its block oracle, so its 26,754 comparisons are control-model checks, not additional independent reference AES vectors.

## Tests prepared, not executed

| Test | Expected pass criterion |
|---|---|
| `aes_axi_tb` default | 525 ciphertext comparisons; 537 acceptances, 12 intentionally dropped on reset; 32 credits; 128 consecutive accepts; stable stalled outputs; exact 20/22 cycle checks |
| `aes_axi_tb`, deterministic noise enabled | Same criteria with `ENABLE_NOISE=1` |
| `aes_axi_tb`, simulated oscillator enabled | Same criteria with both parameters enabled; does not test physical entropy |
| `aes_word_stream_tb` | 3 correct ciphertext blocks/12 words; output stability, rekey and partial-frame reset |
| Vivado OOC synthesis / placement / routing | No errors, resource usage fits target, acceptable setup/hold timing, DRC review |
| Board implementation | Board-specific XDC, correct I/O bank voltage, pinout, clocking, timing and physical tests |

**Blocker:** Vivado, Icarus Verilog, Verilator and Yosys were unavailable in the execution environment. Installing Icarus/Yosys was attempted but network/package retrieval failed. The HDL testbenches therefore have not been compiled or run. The Tcl scripts were syntax/path-tested with stubbed Vivado commands; that does not validate actual Vivado API behavior or implementation. No synthesis, post-route timing, bitstream, real-board test, TVLA or entropy results are claimed.

The archived original Kintex-7 synthesis figures and its simulation PASS record are historical, not results for this release. They were excluded to prevent confusion. Obtain fresh reports before claiming implementation or performance measurements. The 100 MHz/12.8 Gbit/s figures are design targets/theoretical values only.

## Before public hardware claims

1. Run the supplied RTL regressions in Icarus or XSim and review all PASS summaries.
2. Run fresh out-of-context synthesis and placement/routing for the actual target; inspect RAM inference, utilization and timing.
3. Integrate the narrow top or IP into a real system, provide board constraints and verify on hardware.
4. Select a repository license as the rights holder. Do not claim side-channel resistance without physical validation.
