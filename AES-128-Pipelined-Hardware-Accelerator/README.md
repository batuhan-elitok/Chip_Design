# AES-128 Pipelined Hardware Accelerator

A Verilog AES-128 encryption IP for FPGA/SoC integration. The design implements the FIPS 197 forward cipher with a ten-round, fully unrolled datapath, a pipelined key schedule, a 128-bit AXI-Stream-style interface and an output FIFO with backpressure handling. A narrow 32-bit word-stream adapter is included for board-level integration.

**Status:** research/educational RTL. AES mathematics and a source-derived cycle model have passed independent checks. The revised RTL has **not yet been compiled or simulated in an HDL simulator**, nor synthesized, placed or routed in Vivado. Do not interpret the model results as hardware validation.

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

| Property | Design |
|---|---|
| Algorithm | AES-128 encryption, 128-bit key and block |
| Datapath | 9 normal rounds + 1 final round without MixColumns |
| Round implementation | Synchronous S-box ROM + round output register |
| Core latency | 20 registered stages; 20 cycles from input handshake to FIFO-write edge |
| Unstalled wrapper latency | 22 rising-edge intervals between input and output handshakes (model; RTL test pending) |
| Initiation interval | 1 cycle with a stable key and available output credits (model) |
| Output buffering | 32 outstanding block credits, shared by pipeline, FIFO and output register |
| Key changes | Drain old traffic, lock latest key, wait for key schedule, resume |
| Target clock | 100 MHz constraint; timing closure unverified |
| Theoretical peak throughput | 12.8 Gbit/s at 100 MHz, stable key, no stalls; not a measurement |
| Default FPGA target | Kintex-7 `xc7k70tfbv676-1` (reference target, not verified for this revision) |

The block primitive performs independent AES block encryption; it does not implement a secure message mode, authentication, padding, nonce management or decryption. A complete cryptographic system must provide those functions separately.

## Repository layout

```text
rtl/          Synthesizable Verilog (including optional noise experiment)
tb/           Self-checking SystemVerilog testbenches with fixed reference vectors
constraints/  Clock constraint (board pin mapping is not included)
scripts/      Vivado reconstruction, out-of-context build and test scripts
docs/         Interface contracts, limitations and revision notes
results/      Executed model-test output
```

## Quick start

### Vivado (GUI)

Extract the repository and open Vivado. In the Tcl Console run the following, replacing the directory with the extracted project path:

```tcl
cd {C:/path/to/AES-128-Pipelined-Hardware-Accelerator}
source scripts/create_project.tcl
```

The generated `.xpr` is under `build/vivado/aes_axi_stream_wrapper/`. Open **Run Simulation → Run Behavioral Simulation**; in the simulator run `run all`. The default simulation top is `aes_axi_tb`. Select `aes_word_stream_tb` as the simulation top to exercise the 32-bit adapter. A run must reach its `PASS ...` summary; a timeout, `$fatal`, or missing summary means failure.

### Vivado (batch)

Run from the repository root, in a Vivado command shell:

```sh
vivado -mode batch -source scripts/run_xsim.tcl
vivado -mode batch -source scripts/run_ooc.tcl
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_axi_stream_wrapper route
```

The last command attempts out-of-context place and route without allocating the 391-bit wide IP interface to physical package pins. The scripts generate reports under `build/ooc/`. They were checked for Tcl syntax and file paths with mocked commands, not executed in Vivado.

For the narrower top, use:

```sh
vivado -mode batch -source scripts/create_project.tcl -tclargs xc7k70tfbv676-1 aes_word_stream_top
```

To generate a real bitstream, add a board-specific XDC (pin assignments, I/O standards, clock/reset requirements), confirm the chosen FPGA has enough resources, and run implementation with the narrow top or an SoC integration wrapper. The 32-bit adapter reduces the external signal width from 391 to 72 bits; it does not provide a board protocol such as UART/SPI by itself.

### Reproducible verification

With Python 3.9+ and Icarus Verilog 11+ on `PATH`:

```sh
python scripts/run_tests.py
```

The script compiles and runs four RTL configurations: default AXI wrapper, deterministic noise, simulated oscillator noise, and narrow adapter. It fails on a nonzero exit status or missing PASS summary. The testbench vectors are self-contained; no crypto package or network access is needed. **These RTL runs are prepared but not executed in the supplied revision.**

The following standalone Python check was executed successfully and requires only the standard library:

```sh
python scripts/check_model.py
```

It validates all 256 AES S-box entries, 393 independent AES block vectors, key schedule timing, directed FIFO/handshake scenarios, 100,000 randomized control-model cycles and the narrow adapter model. See [model output](results/model_checks.txt) and the [verification report](docs/verification.md).

## Interface and security notes

The wide interface transfers one complete block per `TVALID && TREADY` handshake. The external key is a synchronous sideband input. A different key immediately blocks new plaintext transfers; previously accepted blocks retain the old key. Hold the new key stable while its associated plaintext is waiting. The output maintains `TVALID` and data during a stall. Reset discards all pending transactions but is not a secure memory erase.

The optional noise experiment is disabled by default (`ENABLE_NOISE=0`, `USE_RING_OSC=0`). It is not Boolean masking, an authenticated RNG, or demonstrated DPA resistance. The oscillator synthesis branch needs separate physical validation; do not enable it for production or disable timing/DRC checks globally. See [architecture and integration](docs/architecture.md).

No generated Vivado files, stale reports, project backups, local machine paths or external IP dependencies are included. No license has been assigned in this revision; the repository owner should select one before publishing if reuse is intended.
