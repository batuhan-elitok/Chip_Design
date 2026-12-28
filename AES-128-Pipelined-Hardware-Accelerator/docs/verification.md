# Verification and release audit

## Changes made from the initial revision

| Finding | Revision | Verification status |
|---|---|---|
| New key could coincide with old-key readiness | Gate input on external key equality and expanded-key identity; update the lock only when drained | Verified in Python model and Vivado 2025.2 XSim |
| Clock constraint referenced `clk`, top port was `aclk` | Shared 10 ns `aclk` constraint | Verified in Vivado 2025.2 OOC route (`+4.540 ns` / `+3.692 ns` WNS) |
| 391 scalar I/O bits exceeded package pin limits | OOC IP build and 72-bit `aes_word_stream_top` adapter | Verified in XSim (`aes_word_stream_tb`) and OOC route |
| XPR part differed from historical reports | Default target `xc7k70tfbv676-1`; optional part argument | Verified with fresh Vivado 2025.2 OOC synthesis + P&R |
| Stale external IP and tracked build artifacts | Recreate project from relative RTL paths; removed tracked `build/`, `clockInfo.txt`, `dfx_runtime.txt` | Clean git tree + `.gitignore` |
| Misleading masked-module names and duplicated S-box tables | Renamed round to `aes_round`; shared synchronous BRAM ROM source | 256-entry ROM + 393 vectors pass in model and XSim |
| Ring oscillator enabled by default | Noise and RO opt-in; no default loop waiver | All 3 `aes_axi_tb` parameter combinations pass in XSim |
| `scripts/run_tests.py` only supported Icarus Verilog | Added native Vivado XSim (`xvlog`/`xelab`/`xsim`) runner with log fault checks | 4/4 configurations verified in Vivado 2025.2 XSim |

## Tests executed and verified

| Check | Tool | Result |
|---|---|---|
| Independent GF(2^8) inverse/affine check of S-box ROM | Python 3.12 (`check_model.py`) | 256/256 PASS |
| Source-derived AES mathematical model vs. independent vectors | Python 3.12 (`check_model.py`) | 393/393 PASS |
| Directed & 100,000-cycle randomized control model | Python 3.12 (`check_model.py`) | PASS (26,754 checked, peak 32) |
| `aes_axi_tb` (`ENABLE_NOISE=0, USE_RING_OSC=0`) | Vivado 2025.2 XSim | PASS (537 accepted, 525 checked, 12 reset-discarded, peak=32, consecutive=128, latency=20/22) |
| `aes_axi_tb` (`ENABLE_NOISE=1, USE_RING_OSC=0`) | Vivado 2025.2 XSim | PASS (537 accepted, 525 checked, noise=1, ro=0) |
| `aes_axi_tb` (`ENABLE_NOISE=1, USE_RING_OSC=1`) | Vivado 2025.2 XSim | PASS (537 accepted, 525 checked, noise=1, ro=1) |
| `aes_word_stream_tb` | Vivado 2025.2 XSim | PASS (3 blocks, 12 words, rekey, stalls, partial-frame reset) |
| OOC Synthesis + Place & Route (`aes_axi_stream_wrapper`) | Vivado 2025.2 (`xc7k70tfbv676-1`) | PASS — 2,493 LUT, 4,272 FF, 0 latch, 52 BRAM, WNS `+4.540 ns`, WHS `+0.048 ns` @ 100 MHz |
| OOC Synthesis + Place & Route (`aes_word_stream_top`) | Vivado 2025.2 (`xc7k70tfbv676-1`) | PASS — 2,615 LUT, 4,759 FF, 0 latch, 52 BRAM, WNS `+3.692 ns`, WHS `+0.050 ns` @ 100 MHz |

See [results/model_checks.txt](../results/model_checks.txt) and [results/xsim_and_ooc_summary.txt](../results/xsim_and_ooc_summary.txt) for exact recorded outputs.

## Remaining scope before board deployment

- Board-specific XDC (pin assignments, `IOSTANDARD`, `CFGBVS`/`CONFIG_VOLTAGE`, clocking/reset tree) is intentionally left to the target board integration project.
- Note that the fully unrolled 10-round BRAM S-box architecture consumes 52 BRAM tiles (`2× RAMB36E1 + 100× RAMB18E1`), requiring an FPGA with ≥ 52 BRAM tiles (such as Kintex-7 `xc7k70t`); smaller Artix-7 boards like Basys 3 (50 BRAM tiles) should use the compact iterative [AES-256-GCM](../../AES-256-GCM) core instead.
- Do not claim physical side-channel resistance without hardware TVLA/EM measurements.
