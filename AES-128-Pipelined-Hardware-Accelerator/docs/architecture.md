# Architecture and integration

## Module map

| Module | Responsibility |
|---|---|
| `aes_axi_stream_wrapper` | AXI-style block interface, key locking, reserved credits, FIFO and output holding register |
| `aes_top` | Initial AddRoundKey, ten AES rounds, 20-stage valid pipeline and key warmup |
| `aes_key_expand` | Pipelined AES-128 round-key expansion |
| `next_round_key_gen` | RotWord, synchronous SubWord, Rcon and XOR chain |
| `aes_round` | 16 synchronous S-box lookups, ShiftRows, MixColumns (except last round), registered AddRoundKey |
| `sbox_bram` | Shared source implementation of the 256x8 synchronous S-box ROM; replicated per lookup port |
| `mix_columns_combinational` | GF(2^8) column transformation |
| `aes_word_stream_top` | 32-bit key/plaintext assembly and ciphertext serialization |
| `prng_mask_gen`, `ring_oscillator` | Optional switching-activity research experiment, not a cryptographic mask |

## Wide block interface

All transfers occur on the rising edge of `aclk`. Assert `aresetn=0` for reset; release it synchronously to `aclk` at system level. No clock-domain crossing is provided for key or data.

| Signal | Direction | Bits | Meaning |
|---|---|---:|---|
| `aclk` | in | 1 | System clock |
| `aresetn` | in | 1 | Active-low reset |
| `key` | in | 128 | AES key, synchronous sideband |
| `s_axis_tdata` | in | 128 | Plaintext block |
| `s_axis_tvalid` | in | 1 | Input valid |
| `s_axis_tready` | out | 1 | Input ready |
| `m_axis_tdata` | out | 128 | Ciphertext block |
| `m_axis_tvalid` | out | 1 | Output valid |
| `m_axis_tready` | in | 1 | Output ready |
| `idle` | out | 1 | Empty pipeline/FIFO/output and presented key ready |

The source must maintain `s_axis_tvalid`, `s_axis_tdata` and the associated key until the input handshake. The key is not itself an AXI channel and has no independent key-valid/ready handshake. A different key may be presented before old traffic drains; new data is stalled until the new key is ready. If several keys are presented while no block is pending, the latest presented key is used. If old ciphertext is stalled, a new-key input will wait until the sink drains it; the sink must continue consuming old outputs to make progress. Do not wait for new-key input readiness before consuming old ciphertext.

`idle` becomes true only after all outstanding output blocks have handshaken and the currently presented key is ready. The post-reset key is zero until a different key is locked. The reset clears tracking state and output validity but does not scrub all pipeline/key/FIFO storage. Do not treat `idle` or reset as a secure-zeroization mechanism.

The AXI-style interface has no `TLAST`, `TKEEP` or packet semantics; every transfer is exactly 16 bytes, MSB-first in the hexadecimal representation. For byte-oriented DMA or SoC use, define the endianness and add any required framing externally. The IP is not an AXI4-Lite register peripheral.

## Timing and FIFO credit accounting

One synchronous ROM stage and one round-output register per AES round give 20 registered stages. If a plaintext is accepted at rising edge N, the core result and valid are present after edge N+19, are sampled into the FIFO at N+20, and, with an empty FIFO and ready sink, the wrapper output handshake occurs at N+22. Distinguish the core's 20-stage latency from the wrapper's 22-edge handshake latency.

The input accepts only if `inflight + fifo_count + output_valid < 32`. Every acceptance reserves a credit; the pipeline-to-FIFO and FIFO-to-output transfers merely relocate a credit. The external output handshake releases it. This prevents pipeline outputs from overrunning the FIFO even when the sink stops abruptly. FIFO memory is not asynchronously reset, allowing block-memory inference. When full, input resumes one cycle after a credit becomes available; no combinational ready path runs from the downstream `m_axis_tready` to `s_axis_tready`.

The key schedule continuously expands the locked key; its round 10 settles after 21 sample edges. `keys_ready` also checks the latched key identity and waits at least 22 warmup cycles. Direct users of `aes_top` must guarantee key stability while any accepted blocks remain in the pipeline; use the wrapper for normal integration.

## Narrow integration adapter

`aes_word_stream_top` uses one 32-bit input bus and one 32-bit output bus, each with valid/ready. `in_is_key=1` marks a four-beat key frame; `in_is_key=0` marks a four-beat plaintext frame. Send bits `[127:96]`, `[95:64]`, `[63:32]`, `[31:0]` in that order. Keep the frame tag constant across all four accepted beats. A mid-frame tag mismatch deasserts ready until the correct tag is restored or reset occurs. The final key beat atomically changes the key register. A pending plaintext prevents a subsequent key frame from overtaking it. Each ciphertext is emitted as four words, MSB first. The adapter's `idle` includes partial frames, pending plaintext and the output serializer. Its throughput is lower than the wide core, because a block needs four word transfers plus control overhead.

The port count (72 scalar signal bits, including clock/reset) is below the 391-bit wide interface. This is a logical integration option, not a validated board design. Add external UART/SPI/AXI-Lite logic if that is the actual host interface.

## Optional noise experiment

The original project explored switching activity to obscure power traces. The revised core preserves this experiment behind `ENABLE_NOISE` and `USE_RING_OSC` parameters, defaulting both to zero. With noise enabled but the oscillator disabled, a deterministic seeded LFSR toggles an independent register. The simulation oscillator model is merely a clocked toggle. The synthesis oscillator uses a three-LUT combinational loop and synchronization registers; physical implementation, power, entropy, metastability, health testing, TVLA and attack resistance have not been verified. The loop is intentionally not authorized by default constraints. No masking or DPA-resistance claim is made.

## FPGA implementation boundaries

The original archive contained a Kintex-7 synthesis report and a failed wide-port implementation, but the saved XPR targeted an Artix-7. The revised scripts use the original Kintex-7 reference part consistently by default; another part can be supplied. The full pipeline has many parallel S-box read ports and may exceed the capacity of a small FPGA. ROM inference and packing are tool-dependent. No current utilization, Fmax, power or bitstream results are available. Use out-of-context builds for the wide IP and board-specific top-level constraints for a real device.
