# ML-KEM-768 unified engine — v0.8d2

Development RTL candidate. Not production cryptography. The deterministic internal FIPS 203 operations receive **test-only external entropy**. No onboard RBG, bus bridge, identity authentication or symmetric cipher integration is implemented here.

## Interface

Top: `mlkem_unified_core` (`IMPL=1`, Barrett). One operation at a time; accept `start` only when `start_ready=1`. `operation` is latched at that edge. Ignore `start`/operation changes while busy. Byte streams are in the same order as the standalone cores, with explicit `in_last` and `out_last`.

| operation | Input | Bytes in | Output | Bytes out |
|---|---|---:|---|---:|
| 0 | d \|\| z | 64 | ek \|\| expanded dk | 3584 |
| 1 | ek \|\| m | 1216 | ss \|\| ct | 1120 |
| 2 | expanded dk \|\| ct | 3488 | ss | 32 |
| 3 | invalid command | 0 | none | 0 |

- All transfers occur at rising edge with `valid && ready`, except the explicit reset/abort cancellation contract. This custom interface is not AXI4-Stream. The source must hold data and last stable until acceptance. `in_last` must be 1 only on the final accepted byte. Early last or missing last on the required final beat enters error/wipe. A truncated frame with no more valid beats waits indefinitely until abort/reset; there is no autonomous timeout. Extra bytes following a correctly terminated frame are not accepted, not separately diagnosed.
- `out_last` identifies the last output beat; the consumer must hold off commit until `done=1 && error=0`. `done`/`error` are terminal pulses *after* scratch wipe. Discard partial outputs on abort/reset/error. Reset is synchronous active low; release it to complete the startup wipe. Reset cancels a job without a completion pulse. Pulse abort to cancel an active job (abort during existing wipe is ignored). `start_ready` is low while abort or reset is asserted.
- Invalid operation, key validation failure or sampler failure produces no output and returns an error after wipe. For a well-formed Decaps input with modified ciphertext, implicit rejection returns a different secret and success; no mismatch flag is exposed. The entire 1088-byte comparison and 32-byte mask selection run. Same-key cycle equality is an unexecuted HDL test assertion, not a side-channel guarantee.

## Physical organization (source-level only)

One instance each of `keccak_sponge`, `mlkem_sampler`, `ntt_core`, `ntt_dot_core`, `mlkem_codec`, plus one ROM containing the three operation programs. The standalone controller sources are retained for comparison but are not instantiated by the unified top. `gen_unified_rom.py` expands 12-bit fields from KeyGen/Encaps to 13 bits and makes KeyGen's previously implicit ENCODE width=12 explicit. All 269 instruction fields were checked against independent legacy decoders.

Shared parent byte RAM: 6016 bytes; coefficient bank: 12*256*12 bits = 36864 bits. Output bases: 192, 1376, 4864. Parent wipe writes one byte and one coefficient per clock until address 6015; 6016 wipe clocks nominally. In the active unified top, reset enables opt-in 256-cycle scrub of NTT `mem`, dot `acc`, sampler `mem`; leaf data registers are cleared by reset. Parent resets children on the first WIPE edge, allows parallel scrub on the following edges, and checks child readiness before terminal completion. The updated bench checks these arrays and data registers. This is an unverified RTL candidate, not physical secure erasure. Legacy standalone tops do not enable leaf scrub. Asynchronous multiport parent read structure may infer distributed RAM/registers rather than BRAM; actual resource and timing values unknown.

## Verification

`model/unified_schedule.py` interprets the generated ROM on shared persistent banks with initialization tracking. It performs functional comparisons and model wipe, not edge-level hardware emulation. `tb/tb_unified.sv` uses public independent OpenSSL fixtures, feeds actual KeyGen/Encaps outputs into subsequent RTL transactions, and tests framing, mode latching, stalls, abort/reset, invalid command, altered ciphertext, parent wipe and recovery. The bench has not been compiled or executed here. The strict check exits 2 if no HDL simulator exists. Frozen fixtures are not official NIST ACVP data.
