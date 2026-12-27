# AES-128 Pipelined Hardware Accelerator

A Verilog AES-128 encryption IP for FPGA/SoC integration. The design implements the FIPS 197 forward cipher with a ten-round, fully unrolled datapath, a pipelined key schedule, a 128-bit AXI-Stream-style interface and an output FIFO with backpressure handling. A narrow 32-bit word-stream adapter is included for board-level integration.

**Status:** XSim RTL & Vivado 2025.2 OOC Post-Route verified. All 4 RTL testbench configurations pass in AMD Vivado 2025.2 XSim, the independent Python reference/control models pass, and both integration tops (`aes_axi_stream_wrapper` and `aes_word_stream_top`) close timing cleanly at 100 MHz out-of-context on Kintex-7 `xc7k70tfbv676-1`.

## Architecture

```mermaid
flowchart LR
    IN[128-bit plaintext stream] --> ARK[Initial AddRoundKey]
    K[Key input] --> LOCK[Key lock and warmup]
    LOCK --> KS[11 round keys]
    KS --> ARK
    KS --> PIPE[10 AES rounds / 20 stages]
    ARK --> PIPE
    PIPE --> FIFO[32-entry FIFO + output register]
    FIFO --> OUT[128-bit ciphertext stream]
    FIFO -. credit / drain .-> LOCK
    FIFO -. input ready .-> IN
```

| Property | Design / Verified Measurement |
|---|---|
| Algorithm | AES-128 encryption (FIPS 197), 128-bit key and block |
| Datapath | 9 normal rounds + 1 final round without MixColumns (fully unrolled) |
| Round implementation | Synchronous BRAM S-box ROM + round output register |
| Core latency | 20 registered stages; 20 cycles from input handshake to FIFO-write edge (XSim verified) |
| Unstalled wrapper latency | 22 rising-edge intervals between input and output handshakes (XSim verified) |
| Initiation interval | 1 cycle with a stable key and available output credits (128-block consecutive burst verified in XSim) |
| Output buffering | 32 outstanding block credits, shared by pipeline, BRAM FIFO and output register |
| Key changes | Drain old traffic, lock latest key, wait 22-cycle key-schedule warmup, resume |
| Target / Verified Clock | 100 MHz constraint met post-route (OOC Fmax ~183.15 MHz wide / ~158.53 MHz word-stream) |
| Peak throughput at 100 MHz | 12.8 Gbit/s (1 block/cycle, stable key, unstalled; 100 MHz OOC timing closed) |
| Verified FPGA target | Kintex-7 `xc7k70tfbv676-1` (Vivado 2025.2 OOC Place & Route; 52 BRAM tiles) |

The block primitive performs independent AES block encryption; it does not implement a secure message mode, authentication, padding, nonce management or decryption. For authenticated encryption (AEAD) with compact Artix-7/Basys 3 footprint, see [AES-256-GCM](../AES-256-GCM).

## Verified Post-Route Results (Vivado 2025.2, `xc7k70tfbv676-1`, OOC @ 100 MHz)

| Top Module | Slice LUTs | Slice FFs | Latches | BRAM Tiles | DSPs | WNS (10 ns) | WHS | Est. OOC Fmax |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `aes_axi_stream_wrapper` | **2,493** (6.08%) | **4,272** (5.21%) | **0** | **52** (38.52%) | **0** | **+4.540 ns** | **+0.048 ns** | ~183.15 MHz |
| `aes_word_stream_top` | **2,615** (6.38%) | **4,759** (5.80%) | **0** | **52** (38.52%) | **0** | **+3.692 ns** | **+0.050 ns** | ~158.53 MHz |

Full summary: [results/xsim_and_ooc_summary.txt](results/xsim_and_ooc_summary.txt).

## Repository layout

```text
rtl/          Synthesizable Verilog (including optional noise experiment)
tb/           Self-checking SystemVerilog testbenches with fixed reference vectors
constraints/  Clock constraint (board pin mapping is not included)
scripts/      Vivado project creation, OOC build, Python model and XSim/Icarus regression scripts
docs/         Interface contracts, limitations and verification audit
results/      Executed Python model checks and Vivado 2025.2 XSim/OOC verification summary
```

## Quick start

### Reproducible RTL verification (Vivado XSim or Icarus Verilog)

With Python 3.9+ and **AMD Vivado XSim** (`xvlog`, `xelab`, `xsim` in `VIVADO_BIN`, default `C:\AMDDesignTools\2025.2\Vivado\bin`, or on `PATH`) — or **Icarus Verilog 11+**:

```sh
python scripts/run_tests.py
```

The script compiles and runs all four RTL configurations:
1. `default`: `aes_axi_tb` (`ENABLE_NOISE=0, USE_RING_OSC=0`) — 525 ciphertext checks, 128-cycle full-rate burst, FIFO saturation/backpressure, stalled rekey, reset flush.
2. `noise`: `aes_axi_tb` (`ENABLE_NOISE=1, USE_RING_OSC=0`).
3. `ro_model`: `aes_axi_tb` (`ENABLE_NOISE=1, USE_RING_OSC=1`).
4. `word_stream`: `aes_word_stream_tb` — 32-bit narrow adapter, rekey, stalls, partial-frame reset.

It fails on any nonzero exit status, `Fatal:`, `ERROR:`, `FAIL`, or missing `PASS` summary.

### Standalone Python model check

```sh
python scripts/check_model.py
```

Validates all 256 AES S-box entries, 393 independent AES block vectors, key schedule timing, directed FIFO/handshake scenarios, 100,000 randomized control-model cycles and the narrow adapter model. See [model output](results/model_checks.txt) and the [verification report](docs/verification.md).

### Vivado (batch OOC synthesis & route)

Run from the project root:

```sh
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_axi_stream_wrapper route
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_word_stream_top route
```

Generated checkpoints and logs are placed under `build/` (excluded by `.gitignore`).

### Vivado (GUI)

```tcl
cd {C:/path/to/AES-128-Pipelined-Hardware-Accelerator}
source scripts/create_project.tcl
```

## Interface and security notes

The wide interface transfers one complete block per `TVALID && TREADY` handshake. The external key is a synchronous sideband input. A different key immediately blocks new plaintext transfers; previously accepted blocks retain the old key. Hold the new key stable while its associated plaintext is waiting. The output maintains `TVALID` and data during a stall. Reset discards all pending transactions but is not a secure memory erase.

The optional noise experiment is disabled by default (`ENABLE_NOISE=0`, `USE_RING_OSC=0`). It is not Boolean masking, an authenticated RNG, or demonstrated DPA resistance. The oscillator synthesis branch needs separate physical validation; do not enable it for production or disable timing/DRC checks globally. See [architecture and integration](docs/architecture.md).
