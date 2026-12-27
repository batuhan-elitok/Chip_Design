# Chip Design & Computer Architecture

## About Me

I am a Computer Engineering student at Sakarya University of Applied Sciences (SUBÜ) and a management team member of the SUBÜ ASIC — Chip Design and Edge Artificial Intelligence Community.

My primary interests include digital hardware design, computer architecture, hardware security, and AI accelerators. I focus on developing efficient, modular, and scalable hardware architectures through practical engineering projects and technical research.

## Research & Development Areas

- FPGA & ASIC Design
- Digital Logic & RTL Design
- Computer and Processor Architectures
- Hardware Security & Cryptography
- Cryptographic Hardware Accelerators
- Neural Processing Units (NPU)
- Edge Artificial Intelligence
- Hardware-Software Co-Design
- Functional Verification

## Projects

| Project | Description | Status |
|---|---|---|
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | FPGA-based authenticated encryption hardware implementation. | Published |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | Fully pipelined AES-128 encryption IP featuring a 20-stage datapath, AXI-Stream-style interface, pipelined key expansion, and FIFO-based flow control. | Published — XSim (4/4) & Kintex-7 OOC Post-Route Verified |
| [PolyCrypto — ML-KEM-1024 Hardware Core](./PolyCrypto) | Post-quantum NIST FIPS 203 ML-KEM-1024 (CNSA 2.0) unified BRAM hardware engine (KeyGen, Encaps, Decaps) with parallel leaf zeroization and separated public/secret security wrapper. | Published — XSim & Basys 3 Post-Route Verified |
| [AES-256-GCM Authenticated Encryption Core](./AES-256-GCM) | Compact iterative NIST FIPS 197 + SP 800-38D AES-256-GCM hardware engine (on-the-fly 14-round AES-256, Radix-16 GHASH, 128-bit AXI-Stream, constant-time tag verify, zeroize, and standalone + direct ML-KEM secret-key loader). | Published — OpenSSL 3.5.4, XSim & Basys 3 Post-Route Verified (2,476 LUTs @ 100 MHz) |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | End-to-end post-quantum hybrid CNSA 2.0 hardware system coupling `PolyCrypto` (`mlkem_secure_wrapper`) directly to `AES-256-GCM` over an isolated internal 256-bit secret key channel with system-wide zeroization. | Published — End-to-End XSim & Basys 3 Post-Route Verified (14,780 LUTs / 71.06%) |
| NPU Architecture | Modular neural processing architecture for hardware-accelerated AI inference. | In Development |
| Processor Architectures | Processor datapaths, control units, and instruction execution architectures. | Ongoing |

## Engineering Focus

My projects focus not only on functional correctness but also on architectural efficiency and hardware optimization.

- Power, Performance and Area (PPA)
- Latency and Throughput
- Pipelining and Parallel Processing
- Hardware Resource Optimization
- Timing Analysis
- Simulation and Functional Verification
- Modular and Scalable Architecture Design

## Technologies & Tools

- **Hardware Description:** Verilog, RTL Design
- **Electronic Design Automation:** AMD Vivado, XSim
- **Target Platforms:** FPGA
- **Programming:** C, Python
- **Version Control:** Git, GitHub

## SUBÜ ASIC

As a management team member of SUBÜ ASIC, I contribute to technical research, educational activities, community development, and engineering projects in chip design and edge artificial intelligence.

## About This Repository

This repository serves as a technical portfolio of my chip design, digital hardware, and computer architecture projects.

Each project may include:

- RTL source files
- Testbenches and simulation results
- Architectural documentation
- Synthesis and implementation reports
- FPGA implementation files
- Performance and resource utilization analyses

This repository will continue to evolve with new architectures, research, and engineering projects.
