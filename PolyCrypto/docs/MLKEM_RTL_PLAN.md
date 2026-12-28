# [Historical Design Plan] ML-KEM-768 Controller Integration Plan (v0.8c Gate)

> **Archive Notice:** This document preserves the early v0.8c ML-KEM-768 planning notes. The active, verified RTL implementation has since been upgraded to **ML-KEM-1024 (`K=4, d_u=11, d_v=5`)** with synchronous TDP BRAMs, `mlkem_secure_wrapper`, 10/10 Vivado XSim verification, and Basys 3 Post-Route closure. See [README.md](../README.md), [UNIFIED_INTERFACE.md](UNIFIED_INTERFACE.md), and [TEKNIK_ANALIZ.md](TEKNIK_ANALIZ.md) for current specifications.

This is a historical design plan from the v0.8c milestone.

| Phase | Hardware jobs |
|---|---|
| KeyGen | G(d || k); sample A[i,j] using rho || j || i; six CBD2 polys, six NTTs; three NTT-dot jobs and add error; encode; H(ek); assemble ek/dk. |
| Encaps | Validate ek length and coefficient canonicality; H(ek); G(m || H(ek)); sample A, y, e1, e2; three forward NTTs, four dot jobs, four inverse NTTs; add error and message; compress/encode ciphertext. |
| Decaps | Validate dk/c length and H(ek); unpack u,v; three NTTs, one dot, one inverse; recover m'; G(m' || h), J(z || c); re-encrypt; compare entire ciphertext; select secret without early exit; wipe sensitive state. |

## Memory and control

- Use one physical NTT and one shared Keccak, a dedicated dot engine and codec. The old standalone seed wrapper includes a Keccak instance; do not duplicate it in the final top. Separate seed sampling orchestration from the shared sponge.
- Polynomial bank storage: each poly 256×12 = 3072 bits. Plan three reusable NTT-vector slots (9,216 bits), three row slots (9,216 bits), one accumulator (3,072 bits) and scratch based on lifetime analysis. These are logical planning capacities, not synthesis results or complete system RAM budget. Keep key/ciphertext byte stores and control memory separately sized.
- Stream A rows generated from rho, rather than store all nine polynomials, where scheduling permits. For transpose operation use index order rho || i || j for the row of A^T. Preserve canonical coefficient order.
- Command interface: operation, start/ready, separate typed byte ingress/egress, busy, terminal status; no partial successful outputs after an invalid transaction. Hold outputs stable under backpressure. Provide explicit abort and wipe protocol in the system controller, and handle entropy failure.
- KeyGen d,z and Encaps m must be fresh secure randomness from an independently validated source in a deployed design. Test-only entropy can enter a dedicated verification interface not enabled in production. Current model uses secrets.token_bytes for its research wrapper.
- The bounded hardware sampler must either support continued XOF or report failure safely. No modulo substitution for rejection sampling. Decapsulation compare and secret selection must have constant schedule for same-length valid-key ciphertexts; do not reveal the implicit rejection decision through status, timing, or data buses. No unauthenticated peer identity claims.
- Before attaching AES/ChaCha, review actual AXI/stream contracts, key widths, byte ordering and reset behavior. KEM shared secret feeds a protocol-specified KDF, authenticated handshake and AEAD keys. Do not expose secrets in debug/CI. Avoid nonce reuse and never release unauthenticated plaintext. AES-GCM support must be verified, not assumed from a raw AES block core.

## Verification gates

1. HDL compilation and all existing benches; fix failures in a reviewed commit rather than silently alter golden vectors.
2. Official ACVP fixtures from pinned revision + hash, exact model/RTL raw ek/dk/c/ss comparison. Include key checks and implicit rejection. OpenSSL oracle is an additional independent implementation check, not certification.
3. Dot core candidate: compare all four reducers, 24 vectors, stalls, invalid and abort cases. Model predicts 2816 cycles from start (384*6+256*2), 2560 for malformed full block. Neither is measured in RTL yet.
4. End-to-end KEM tests: deterministic seed, input gaps, output stalls, reset in every sensitive phase, malformed length, invalid key encoding, ciphertext mutation, repeated calls, abort/zeroize and randomized model comparison.
5. Target FPGA synth/route and board validation, then integration test with existing AES and ChaCha. Security hardening is not optional for real-world usage; optimized variants and advanced experiments can follow the first functional release.

## v0.8c1 implementation checkpoint

The deterministic KeyGen-only top and actual ROM schedule are now present. Read KEYGEN_INTERFACE.md for the precise memory map, commands, interface, logical scrub and current gaps. Parent RAM is 60,928 logical bits; this replaces the earlier rough lifetime estimate for this particular KeyGen design, not for full KEM. Encaps/Decaps and shared full-KEM operation routing are pending. Model verification does not validate HDL.

## v0.8c2 checkpoint

Encaps standalone top and ROM (85 instructions) implemented as a candidate, functional interpreter verified against OpenSSL. See Encaps interface (`ENCAPS_INTERFACE.md`) and `REVIEW_v08c2.md`. Separate tops are interim; final design needs one datapath, complete zeroization, framing and entropy. FIPS 203 Appendix B permits the 840-byte bound with required failure cleanup; earlier descriptions of an inherent deviation are superseded. Decaps and unified KEM remain pending.

## v0.8c3 checkpoint

Standalone Decaps candidate plus static ROM implemented; see DECAPS_INTERFACE.md. Functional ROM chain tested. Shared physical datapath across all operations and complete leaf zeroization/framing are next. No cycle-equality or timing proof until the new HDL bench actually runs. The Decaps parent uses 84,992 logical bits, conservative address layout. Full model regression did not complete as a single invocation, focused new tests did.
