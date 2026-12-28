---
name: Feature Request / Architecture Proposal
about: Propose a new cryptographic core, SoC wrapper, formal proof, or FPGA optimization
title: "[Feature]: "
labels: enhancement
---

### Summary
Briefly describe the proposed enhancement and which core(s) it affects.

### Engineering Motivation
Explain the target PPA, security, verification, or SoC integration benefit (e.g., shared Keccak/NTT, AXI DMA, TVLA masking, board support).

### Acceptance Criteria / Verification Plan
- [ ] Reference model / oracle check (OpenSSL / NIST ACVP / KAT)
- [ ] RTL simulation (XSim & Icarus Verilog)
- [ ] Strict Verilator lint & formal invariants (if applicable)
- [ ] Post-Route FPGA PPA report (if RTL changes)
