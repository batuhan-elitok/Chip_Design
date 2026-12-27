# PolyCrypto roadmap

| Sürüm | Kapsam | Durum |
|---|---|---|
| v0.1–v0.3 | Modular arithmetic, reducers, butterfly | Model PASS / RTL açık |
| v0.4–v0.5 | NTT/INTT, base case | Model PASS / RTL açık |
| v0.6 | Polynomial scheduler, SHA3/SHAKE | Model PASS / RTL açık |
| v0.7 | Sampling, packing, compression | Model PASS / RTL adayı |
| v0.8a | ML-KEM-768 K-PKE software reference, external vectors | Reference PASS / ACVP pending |
| v0.8b | Deterministic KEM model, external interoperability | OpenSSL byte-exact PASS / ACVP pending |
| v0.8c | Matrix-vector scheduler, shared hash, KEM RTL | Dot candidate added / top-level pending |
| v0.9 | Optimization, security, timing/area, board | Plan |
| v1.0 | Integrated crypto engine, AES/ChaCha + ML-KEM | Plan |
| v2.0+ | ML-DSA, shared arithmetic, secure boot, RISC-V | Long-term |

## v0.8 execution order

1. Run all eight HDL benches and fix discrepancies before stable release. Review FIPS 203 errata and ACVP vector format; record exact source versions.
2. K-PKE: matrix generation with correct index order (rho || j || i for A), CBD sampling/nonces, NTT-domain vector multiply and accumulate, Encode/Decode and ciphertext compression. Test software against independent FIPS 203 references.
3. KEM: deterministic internal KeyGen(d,z), Encaps(ek,m), Decaps(dk,c), input checks and implicit rejection. Official vectors and external OpenSSL interoperability are mandatory; current OpenSSL smoke baseline is only a reference environment.
4. Design shared resource controller, memory layout and ready/valid arbitration. Reuse current NTT directly for NTT-domain operations; avoid redundant forward/inverse transforms. Integrate standalone components without duplicating physical Keccak where possible.
5. Hardware top and system testbench; invalid inputs, fault/error handling, constant-time sensitive paths, reset/zeroization, randomness interface. No user or production secrets in tests.

## Release gates

- Independent oracle, model tests, real HDL simulation, documented interfaces and reset/stall/error semantics.
- Target FPGA, synth/post-route utilization and timing, representative throughput/power estimate. Clearly distinguish model/RTL/FPGA results.
- Integrated KEM official known-answer tests, independent interoperability, malformed input tests, implicit rejection and key lifecycle. No production claims without independent security audit.
- Parent Chip_Design repo: single PolyCrypto tree, existing AES and ChaCha unchanged until reviewed integration, CI at parent root, tagged releases only after validation.

## v0.8b status

Software reference and independent OpenSSL oracle passed; see reports/run_checks_v08b.txt. A new NTT-domain dot-product RTL candidate and cycle model are included. All actual HDL validation and full KEM controller remain open. Do not tag v1.0 until release gates are met. User intends to defer manual trials and alternative architecture experiments until the first functional v1.0.

## v0.8c1 — first hardware integration checkpoint

| Component | Status |
|---|---|
| KeyGen static schedule (80 instructions) | Executed, byte-exact OpenSSL PASS |
| KeyGen RTL top + full-system bench | Candidate, HDL gate blocked |
| v0.8c2 Encaps schedule/controller | Next |
| v0.8c3 Decaps, implicit rejection and joint controller | Pending |
| v0.9 functional RTL gates, ACVP, system integration | Pending |
| v1.0 verified baseline | Pending |

Experimental performance variants deferred until v1.0. No manual user tests requested at this stage; real HDL/synthesis/board checks remain mandatory release gates. See KEYGEN_INTERFACE.md for bounded sampler, entropy, logical wipe and fixed stream limitations.

## v0.8c2 update

Encaps standalone RTL and 85-instruction ROM delivered; schedule verified against OpenSSL, actual HDL blocked. KeyGen remains unchanged. Re-review corrected SampleNTT bound interpretation: 840 bytes corresponds to the permitted minimum 280 iterations (FIPS 203 Appendix B); complete intermediate destruction is still required. Next v0.8c3 Decaps with implicit rejection, then unified common datapath, framing/entropy/zeroization and real RTL gates. v1.0 release blocked until all mandatory gates, including AES/ChaCha, FPGA and official vector tests, pass. Ten benches now present; no user manual tests requested yet.

## v0.8c3 update

Decaps standalone candidate, 104-instruction ROM, independent OpenSSL valid/modified ciphertext verification, and end-to-end schedule chain delivered. All three functional ROM interpreters are available. Next v0.8d: unify the three programs and one physical datapath, explicit framing and complete leaf zeroization. Real HDL strict gate remains blocked (exit 2), including all eleven benches. Full regression timed out before aggregate exit; focused Decaps and chain tests completed independently. Do not promote to v1.0 without RTL, ACVP, entropy/key lifecycle, AES/ChaCha system integration and FPGA gates. Experimental optimizations stay deferred until functional baseline.

## v0.8d update — unified controller candidate

One shared datapath, three ROM programs (269 instructions), latched operation and explicit stream last flags. New shared-scratch model and independent OpenSSL test vectors passed; actual RTL strict gate still blocked. Twelve HDL benches now present. **Next v0.8d2:** explicit leaf-memory/register scrub and verification; then v0.9 actual HDL + official ACVP, entropy/frame/key lifecycle, bus and AES/ChaCha integration, FPGA. Do not promote to v1.0 until mandatory release gates pass. No experimental throughput/area variants before the verified baseline.

## v0.8d2 audit-driven checkpoint

Read [REVIEW_v08d2.md](REVIEW_v08d2.md). Active unified leaf scrub candidate, padding rewrite, fixture I/O, pre-synthesis clock constraints and root CI prepared. Real HDL/lint remains blocked; no claim of FPGA or production validation. Next: actual HDL/lint, synchronous BRAM migration with explicit port schedule, ACVP, entropy/secret output/timeout and AES/ChaCha integration before v1. Experimental pipelines and alternate algorithms remain deferred.
