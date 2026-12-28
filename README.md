# Hardware Cryptography (FPGA & ASIC)

[![Hardware Cryptography CI](https://github.com/batuhan-elitok/Hardware-Cryptography/actions/workflows/ci.yml/badge.svg)](https://github.com/batuhan-elitok/Hardware-Cryptography/actions/workflows/ci.yml) [![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](./LICENSE) [![NIST PQC](https://img.shields.io/badge/NIST-FIPS_203_%7C_204_%7C_197-0A66C2.svg)](#english) [![Formal SVA](https://img.shields.io/badge/Formal-SymbiYosys_Proved-1B7F3A.svg)](#formal-security-verification--soc-software-layer) [![Target](https://img.shields.io/badge/FPGA-Artix--7_100_MHz-6E40C9.svg)](#verified-fpga-post-route-ppa-summary-amd-vivado-20252) [![Release](https://img.shields.io/github/v/release/batuhan-elitok/Hardware-Cryptography?color=0969DA)](https://github.com/batuhan-elitok/Hardware-Cryptography/releases)

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

Open-source FPGA and ASIC **hardware cryptography** suite implementing CNSA 2.0 post-quantum algorithms (**NIST FIPS 203 ML-KEM-1024**, **NIST FIPS 204 ML-DSA-87**, and an isolated-key **PQC Hybrid CNSA 2.0** system) alongside authenticated and pipelined symmetric accelerators (**AES-256-GCM**, **AES-128 Pipelined**, **ChaCha20-Poly1305**).

Every core is designed in synthesizable Verilog/SystemVerilog with cycle-accurate simulation, independent oracle verification (OpenSSL 3.5+ / NIST ACVP / KAT), and post-route FPGA timing closure on AMD Vivado.

### Cryptographic & Hardware Scope

- Post-Quantum Key Encapsulation (**NIST FIPS 203 ML-KEM-1024**)
- Post-Quantum Digital Signatures (**NIST FIPS 204 ML-DSA-87**)
- CNSA 2.0 Hybrid Hardware Coupling (`ML-KEM-1024 + AES-256-GCM`)
- Authenticated Encryption (**AES-256-GCM**, **ChaCha20-Poly1305**) & Pipelined **AES-128**
- Hardware Security Primitives (isolated secret-key buses, parallel leaf zeroization, constant-time tag verification, watchdog fault handling)
- End-to-End Verification (SystemVerilog testbenches, Vivado XSim, Icarus Verilog, Verilator, OpenSSL 3.5+, NIST ACVP)

### Hardware Cores

| Project | Description | Status |
|---|---|---|
| [ML-DSA-87 — Post-Quantum Digital Signature Core](./ML_DSA_87) | Post-quantum NIST FIPS 204 ML-DSA-87 (CNSA 2.0 / NIST Level 5) unified BRAM hardware core (KeyGen, Sign with hardware rejection loop, Verify, parallel zeroize) featuring a 2-DSP 4-stage Solinas multiplier, 0-DSP `Decompose`, 64-bit lane Keccak, Pure+Internal modes, production TRNG/channel-isolated wrapper, **AXI4-Lite/AXI4-Stream SoC wrapper**, **SymbiYosys formal k-induction proof**, plus Basys 3 115,200-baud USB-UART board bitstream & PC demo client. | Published — Core + AXI + UART (10/10), Formal Proved, ACVP, OpenSSL 3.5+ & Basys 3 100 MHz Bitstream (`11,839` LUTs, WNS `+0.418 ns`, 2 DSPs) |
| [PolyCrypto — ML-KEM-1024 Hardware Core](./PolyCrypto) | Post-quantum NIST FIPS 203 ML-KEM-1024 (CNSA 2.0 / AES-256 security level) unified BRAM hardware engine (KeyGen, Encaps, Decaps) with 4-stage Barrett pipeline, 64-bit lane Keccak, parallel leaf zeroization, public/secret channel separation, **AXI4-Lite/AXI4-Stream SoC wrapper + 32-bit DMA width adapters**, and **SymbiYosys formal k-induction proof**. | Published — Core + AXI + DMA (12/12), Formal Proved & Basys 3 Post-Route Verified (`10,942` LUTs @ 100 MHz) |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | End-to-end post-quantum hybrid CNSA 2.0 hardware system coupling `PolyCrypto` (`mlkem_secure_wrapper`) directly to `AES-256-GCM` over an isolated internal 256-bit secret key channel, plus Basys 3 115,200-baud USB-UART board wrapper & PC Python demo client. | Published — Core + UART XSim (14/14) & Basys 3 100 MHz Bitstream Verified (14,220 LUTs full board) |
| [AES-256-GCM Authenticated Encryption Core](./AES-256-GCM) | Compact iterative NIST FIPS 197 + SP 800-38D AES-256-GCM hardware engine (on-the-fly 14-round AES-256, Radix-16 GHASH, 128-bit AXI-Stream, constant-time tag verify, zeroize, and standalone + direct ML-KEM secret-key loader). | Published — OpenSSL 3.5.4, XSim & Basys 3 Post-Route Verified (2,476 LUTs @ 100 MHz) |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | Fully pipelined AES-128 encryption IP featuring a 20-stage datapath, AXI-Stream-style interface, pipelined key expansion, and FIFO-based flow control. | Published — XSim (4/4) & Kintex-7 OOC Post-Route Verified |
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | RFC 8439 FPGA authenticated encryption (AEAD) core with Basys 3 UART top-level wrapper, 11 Vivado testbenches, and Python golden model. | Published — XSim (11/11) & Basys 3 Full-System Verified (6,646 LUTs @ 75 MHz) |

### Verified FPGA Post-Route PPA Summary (AMD Vivado 2025.2)

| Core / System | Target FPGA | Slice LUTs | Slice FFs | BRAM Tiles | DSP48E1 | Est. Fmax / Clock | Verification |
|---|---|---:|---:|---:|---:|---|---|
| [ML-DSA-87 (FIPS 204 Wrapper)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11,597** (55.75%) | **3,412** (8.20%) | **16.5** | **2** | 100 MHz closed (`WNS +0.106 ns`, 0.290 W) | XSim/Icarus 10/10 · Formal SVA · ACVP · OpenSSL 3.5+ · C Exhaustive |
| [ML-DSA-87 (Board+UART Bitstream)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11,839** (56.92%) | **3,613** (8.69%) | **16.5** | **2** | 100 MHz closed (`WNS +0.418 ns`, 0.322 W) | UART+AXI XSim/Icarus 10/10 · Bitstream 0 DRC |
| [PolyCrypto (`ML-KEM-1024`)](./PolyCrypto) | Basys 3 (`xc7a35t`) | **10,942** (52.61%) | **2,487** (5.98%) | **5.0** | **9** | 100 MHz closed (~103.5 MHz, 0.264 W) | XSim/Icarus 12/12 · Formal SVA · OpenSSL 3.5.4 · ACVP |
| [PQC Hybrid CNSA 2.0 (Board+UART)](./PQC_Hybrid_CNSA2) | Basys 3 (`xc7a35t`) | **14,220** (68.37%) | **6,563** (15.78%) | **9.5** | **9** | 100 MHz closed (`WNS +0.087 ns`, 0.295 W) | Core + UART XSim 14/14 · Bitstream 0 DRC |
| [AES-256-GCM](./AES-256-GCM) | Basys 3 (`xc7a35t`) | **2,476** (11.90%) | **3,046** (7.32%) | **4.5** | **0** | 100 MHz closed (~112.2 MHz) | XSim · OpenSSL 3.5.4 · NIST KAT |
| [ChaCha20-Poly1305 (Full Sys)](./ChaCha20_Poly1305) | Basys 3 (`xc7a35t`) | **6,646** (31.95%) | **5,295** (12.73%) | **0.0** | **16** | 75 MHz closed (Core ~84.5 MHz) | XSim/Icarus 11/11 · Golden Model 6/6 |
| [AES-128 Pipelined](./AES-128-Pipelined-Hardware-Accelerator) | Kintex-7 (`xc7k70t`) | **2,493** (6.08%) | **4,272** (5.21%) | **52.0** | **0** | 100 MHz closed (~183.2 MHz) | XSim 4/4 · 12.8 Gbit/s peak |

### Literature Comparison on AMD/Xilinx Artix-7 FPGAs

Published academic benchmarks below target larger `Artix-7` parts (`XC7A100T` / `XC7A200T`) and optimize primarily for minimum latency using higher LUT, BRAM, and DSP budgets. The cores in this repository target the entry-level **Basys 3 (`XC7A35T`, 20,800 LUTs)** with full NIST FIPS 203/204 compliance, isolated public/secret channels, automatic parallel zeroization, and AXI4-Lite/AXI4-Stream SoC wrappers.

#### ML-KEM-1024 / Kyber-1024 (Artix-7)

| Design | Device | LUTs | FFs | BRAM | DSP | Freq (MHz) | Latency (KG / Enc / Dec) | Enc ATP (`kLUT·ms`) | Notes |
|---|---|---:|---:|---:|---:|---:|---|---:|---|
| **This Work (`PolyCrypto`, FIPS 203)** | Artix-7 `xc7a35t` | **10,942** | **2,487** | **5.0** | **9** | **100.0** *(~103.5)* | `1.40 / 1.67 / 2.29 ms` | `18.3` | Unified microcode + isolated `pub/sec` + zeroize + AXI/DMA + Formal SVA |
| Xing & Li (*IACR TCHES 2021*) | Artix-7 | 7,412 | 4,644 | 3 | 2 | 161.0 | `58.3 / 70.3 / 86.4 µs` | `0.52` | Compact multi-level Kyber-512/768/1024 |
| Dang, Mohajerani & Gaj (*IEEE TC 2023*) | Artix-7 | 11,884 | 10,380 | 15 | 8 | 210.0 | `40.6 / 55.5 / 218.3 µs` | `0.66` | High-speed Kyber-1024 accelerator |

#### ML-DSA-87 / Dilithium-5 (Artix-7)

| Design | Device | LUTs | FFs | BRAM | DSP | Freq (MHz) | Latency (KG / Sign / Ver) | Ver ATP (`kLUT·ms`) | Notes |
|---|---|---:|---:|---:|---:|---:|---|---:|---|
| **This Work (`ML_DSA_87`, FIPS 204)** | Artix-7 `xc7a35t` | **11,597** | **3,412** | **16.5** | **2** | **100.0** *(Board ~104.4)* | `2.11 / 3.71* (~10.7 avg) / 2.26 ms` | `26.2` | **2.6×–4.6× fewer LUTs, 5×–15.5× fewer DSPs**; fits Basys 3 + AXI/UART + Formal SVA |
| Zhao et al. (*IACR TCHES 2022*) | Artix-7 `xc7a200t` | 29,998 | 10,366 | 11 *(18Kb)* | 10 | 96.9 | `90 / 505 / 93 µs` | `2.79` | Segmented-pipeline MDC NTT (Dilithium-5) |
| Land, Sasdrich & Güneysu (*CARDIS 2021*) | Artix-7 | 44,653 | 13,814 | 45 | 31 | 140.0 | `51.0 / 70.4 / 52.7 µs` | `2.35` | Parallel NTT core (Dilithium-5) |
| Beckwith, Nguyen & Gaj (*ICFPT 2021*) | Artix-7 | 53,187 | 28,318 | 29 | 16 | — | Multi-level unified | — | High-performance unified Dilithium-2/3/5 |

*\*ML-DSA-87 Sign latency is `3.71 ms` for 1 rejection iteration (including streaming I/O and 8,192-cycle auto-zeroize) and `~10.7 ms` at the FIPS 204 expected average (~5.1 rejection iterations, +1.71 ms per extra iteration).*

### Formal Security Verification & SoC Software Layer

- **SymbiYosys Formal Proofs (`mode prove` + Z3):** [`PolyCrypto/formal/mlkem_wrapper.sby`](./PolyCrypto/formal/mlkem_wrapper.sby) and [`ML_DSA_87/formal/mldsa87_wrapper.sby`](./ML_DSA_87/formal/mldsa87_wrapper.sby) mathematically prove (via full k-induction over unconstrained symbolic cores) strict `pub_out`/`sec_out` mutual exclusion, zero-value gating, immediate `rng_fault` blocking & abort, fault lockout with zeroize-only clearing, and AXI4-Lite secret non-interference in CI.
- **SoC Bare-Metal C11 HAL & 32-bit DMA Adapters:** [`software/include/pqc_axi_hal.h`](./software/include/pqc_axi_hal.h) (see [`software/README.md`](./software/README.md)) provides zero-dependency MMIO helpers verified under `gcc -std=c11 -Wall -Wextra -Werror -Wpedantic`, paired with [`axis_dma_32to8` / `axis_dma_8to32`](./PolyCrypto/rtl/axis_dma_adapter.v) (`tkeep`/`tlast` support including 4,627-byte ML-DSA-87 signatures).

### PQC Hybrid CNSA 2.0 System Architecture

```mermaid
flowchart LR
    RNG["External TRNG / DRBG<br/>(rng_valid/data/fault)"] --> MLKEM["PolyCrypto<br/>ML-KEM-1024 Wrapper<br/>(FIPS 203 · BRAM Core)"]
    MLKEM -- "pub_out (ek / ct)" --> PUB["Public I/O Bus"]
    MLKEM == "Isolated 256-bit Secret Key Channel<br/>(ss never leaves chip boundary)" ==> KLOAD["key_stream_loader<br/>(Internal 256-bit Key)"]
    KLOAD --> AES["AES-256-GCM Core<br/>(14-Round AES-256 + Radix-16 GHASH)"]
    PT["128-bit AXI-Stream<br/>AAD + Plaintext / Ciphertext"] <--> AES
    Z["sys_zeroize / Watchdog"] -. "Parallel Wipe" .-> MLKEM
    Z -. "Clear Key / H / GHASH / Tag" .-> AES
```

### Engineering Focus

- Power, Performance, and Area (PPA)
- Latency and Throughput
- Pipelining and Parallel Processing
- Hardware Resource Optimization (BRAM / DSP / LUT balance)
- Timing Analysis & Place-and-Route Closure
- Cycle-Accurate Simulation and Independent Oracle Verification
- Modular and Scalable Architecture Design

### Technologies & Tools

- **Hardware Description & Verification:** Verilog, SystemVerilog, SVA (Formal Assertions)
- **Electronic Design Automation & Formal:** AMD Vivado, XSim, Icarus Verilog, Verilator, SymbiYosys (Yosys + Z3)
- **SoC & Interfaces:** AXI4-Lite, AXI4-Stream, 32-bit DMA Width Adapters, USB-UART (`115,200 8N1`)
- **Target Platforms:** FPGA (Artix-7 / Basys 3, Kintex-7)
- **Software & Reference Verification:** C11 (Bare-Metal HAL), Python, OpenSSL 3.5+, NIST ACVP / KAT
- **Version Control & CI:** Git, GitHub, GitHub Actions (7-Job Hardware & Formal CI)

### Getting Started

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography

# Run unified single-command verification across all 6 hardware cores (Vivado XSim or Icarus Verilog)
python scripts/verify_all.py

# Or target specific core(s) with strict OpenSSL 3.5+ oracle enforcement
python scripts/verify_all.py --require-oracle --core ml-dsa-87 --core polycrypto
```

Each core directory contains its own setup, simulation, ACVP/oracle verification, and Vivado synthesis/bitstream instructions in its `README.md`.

### License, Security & Citation

This repository is licensed under the [Apache License 2.0](./LICENSE) — see [NOTICE](./NOTICE) for third-party BSD 2-Clause RTL attributions under `ChaCha20_Poly1305/`. For cryptographic scope and vulnerability reporting, see [SECURITY.md](./SECURITY.md); for contribution guidelines, release history, and academic citation, see [CONTRIBUTING.md](./CONTRIBUTING.md), [CHANGELOG.md](./CHANGELOG.md), and [CITATION.cff](./CITATION.cff).

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

CNSA 2.0 kuantum-sonrası algoritmaları (**NIST FIPS 203 ML-KEM-1024**, **NIST FIPS 204 ML-DSA-87** ve dahili izole anahtar kanallı **PQC Hybrid CNSA 2.0**) ile kimlik doğrulamalı ve boru hatlı simetrik donanım hızlandırıcılarını (**AES-256-GCM**, **AES-128 Pipelined**, **ChaCha20-Poly1305**) bir araya getiren açık kaynak FPGA ve ASIC **donanım kriptografisi** deposu.

Her çekirdek sentezlenebilir Verilog/SystemVerilog ile tasarlanmış; döngü-duyarlı simülasyon, bağımsız referans doğrulaması (OpenSSL 3.5+ / NIST ACVP / KAT) ve AMD Vivado üzerinde sentez sonrası (post-route) FPGA zamanlama kapanışı ile doğrulanmıştır.

### Kriptografi ve Donanım Güvenliği Kapsamı

- Kuantum-Sonrası Anahtar Kapsülleme (**NIST FIPS 203 ML-KEM-1024**)
- Kuantum-Sonrası Dijital İmza (**NIST FIPS 204 ML-DSA-87**)
- CNSA 2.0 Hibrit Donanım Entegrasyonu (`ML-KEM-1024 + AES-256-GCM`)
- Kimlik Doğrulamalı Şifreleme (**AES-256-GCM**, **ChaCha20-Poly1305**) ve Boru Hatlı **AES-128**
- Donanım Güvenliği Mekanizmaları (izole gizli anahtar veri yolları, paralel alt-birim sıfırlama, sabit zamanlı etiket doğrulama, watchdog hata yönetimi)
- Uçtan Uca Doğrulama (SystemVerilog testbench'leri, Vivado XSim, Icarus Verilog, Verilator, OpenSSL 3.5+, NIST ACVP)

### Donanım Çekirdekleri

| Proje | Açıklama | Durum |
|---|---|---|
| [ML-DSA-87 — Kuantum-Sonrası Dijital İmza Çekirdeği](./ML_DSA_87) | Kuantum-sonrası NIST FIPS 204 ML-DSA-87 (CNSA 2.0 / NIST Seviye 5) birleşik BRAM donanım çekirdeği (KeyGen, donanım rejection döngülü Sign, Verify, paralel zeroize); 2-DSP 4 aşamalı Solinas çarpıcı, 0-DSP `Decompose`, 64-bit lane Keccak, Pure+Internal modlar, üretim TRNG/kanal-izole sarmalayıcısı, **AXI4-Lite/AXI4-Stream SoC sarmalayıcısı**, **SymbiYosys formal kanıtı** + Basys 3 115.200 baud USB-UART kart bitstream'i ve PC demo istemcisi ile. | Yayında — Çekirdek + AXI + UART (10/10), Formal Proved, ACVP, OpenSSL 3.5+ ve Basys 3 100 MHz Bitstream (`11.839` LUT, WNS `+0,418 ns`, 2 DSP) |
| [PolyCrypto — ML-KEM-1024 Donanım Çekirdeği](./PolyCrypto) | Kuantum-sonrası NIST FIPS 203 ML-KEM-1024 (CNSA 2.0 / AES-256 güvenlik seviyesi) birleşik BRAM donanım motoru (KeyGen, Encaps, Decaps); 4 aşamalı Barrett pipeline, 64-bit lane Keccak, paralel bellek silme, açık/gizli kanal ayrımı, **AXI4-Lite/AXI4-Stream SoC sarmalayıcısı + 32-bit DMA adaptörleri** ve **SymbiYosys formal kanıtı** ile. | Yayında — Çekirdek + AXI + DMA (12/12), Formal Proved ve Basys 3 Post-Route Doğrulandı (`10.942` LUT @ 100 MHz) |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | `PolyCrypto` (`mlkem_secure_wrapper`) ile `AES-256-GCM` çekirdeğini izole dahili 256-bit gizli anahtar kanalıyla birleştiren uçtan uca CNSA 2.0 donanım sistemi + Basys 3 115.200 baud USB-UART kart sarmalayıcısı ve PC Python demo istemcisi. | Yayında — Çekirdek + UART XSim (14/14) ve Basys 3 100 MHz Bitstream Doğrulandı (14.220 LUT tam kart) |
| [AES-256-GCM Kimlik Doğrulamalı Şifreleme Çekirdeği](./AES-256-GCM) | Kompakt iteratif NIST FIPS 197 + SP 800-38D AES-256-GCM donanım motoru (on-the-fly 14 turlu AES-256, Radix-16 GHASH, 128-bit AXI-Stream, sabit-zamanlı Tag doğrulama, `zeroize` ve Standalone + doğrudan ML-KEM gizli anahtar yükleyici). | Yayında — OpenSSL 3.5.4, XSim ve Basys 3 Post-Route Doğrulandı (2.476 LUT @ 100 MHz) |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | 20 aşamalı veri yolu, AXI-Stream benzeri arayüz, pipelined anahtar genişletme ve FIFO tabanlı akış kontrolüne sahip AES-128 şifreleme IP'si. | Yayında — XSim (4/4) ve Kintex-7 OOC Post-Route Doğrulandı |
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | RFC 8439 FPGA kimlik doğrulamalı şifreleme (AEAD) çekirdeği; Basys 3 UART üst modülü, 11 Vivado testbench'i ve bağımsız Python referans modeli ile. | Yayında — XSim (11/11) ve Basys 3 Tam Sistem Doğrulandı (6.646 LUT @ 75 MHz) |

### Doğrulanmış FPGA Post-Route PPA Karşılaştırması (AMD Vivado 2025.2)

| Çekirdek / Sistem | Hedef FPGA | Slice LUT | Slice FF | BRAM | DSP48E1 | Saat / Tahmini Fmax | Doğrulama |
|---|---|---:|---:|---:|---:|---|---|
| [ML-DSA-87 (FIPS 204 Wrapper)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11.597** (%55,75) | **3.412** (%8,20) | **16,5** | **2** | 100 MHz kapalı (`WNS +0,106 ns`, 0,290 W) | XSim/Icarus 10/10 · Formal SVA · ACVP · OpenSSL 3.5+ · C Exhaustive |
| [ML-DSA-87 (Kart+UART Bitstream)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11.839** (%56,92) | **3.613** (%8,69) | **16,5** | **2** | 100 MHz kapalı (`WNS +0,418 ns`, 0,322 W) | UART+AXI XSim/Icarus 10/10 · Bitstream 0 DRC |
| [PolyCrypto (`ML-KEM-1024`)](./PolyCrypto) | Basys 3 (`xc7a35t`) | **10.942** (%52,61) | **2.487** (%5,98) | **5,0** | **9** | 100 MHz kapalı (~103,5 MHz, 0,264 W) | XSim/Icarus 12/12 · Formal SVA · OpenSSL 3.5.4 · ACVP |
| [PQC Hybrid CNSA 2.0 (Kart+UART)](./PQC_Hybrid_CNSA2) | Basys 3 (`xc7a35t`) | **14.220** (%68,37) | **6.563** (%15,78) | **9,5** | **9** | 100 MHz kapalı (`WNS +0,087 ns`, 0,295 W) | Çekirdek + UART XSim 14/14 · Bitstream 0 DRC |
| [AES-256-GCM](./AES-256-GCM) | Basys 3 (`xc7a35t`) | **2.476** (%11,90) | **3.046** (%7,32) | **4,5** | **0** | 100 MHz kapalı (~112,2 MHz) | XSim · OpenSSL 3.5.4 · NIST KAT |
| [ChaCha20-Poly1305 (Tam Sistem)](./ChaCha20_Poly1305) | Basys 3 (`xc7a35t`) | **6.646** (%31,95) | **5.295** (%12,73) | **0,0** | **16** | 75 MHz kapalı (Core ~84,5 MHz) | XSim/Icarus 11/11 · Golden Model 6/6 |
| [AES-128 Pipelined](./AES-128-Pipelined-Hardware-Accelerator) | Kintex-7 (`xc7k70t`) | **2.493** (%6,08) | **4.272** (%5,21) | **52,0** | **0** | 100 MHz kapalı (~183,2 MHz) | XSim 4/4 · 12,8 Gbit/s tepe |

### AMD/Xilinx Artix-7 Literatür Karşılaştırması

Aşağıdaki akademik çalışmalar çoğunlukla daha büyük `Artix-7` çiplerini (`XC7A100T` / `XC7A200T`) hedefler ve daha yüksek LUT/BRAM/DSP bütçesiyle en düşük gecikmeye odaklanır. Bu depodaki tasarımlar ise giriş seviyesi **Basys 3 (`XC7A35T`, 20.800 LUT)** üzerinde tam NIST FIPS 203/204 uyumluluğu, izole açık/gizli kanallar, otomatik paralel zeroize ve AXI4-Lite/AXI4-Stream SoC sarmalayıcılarını tek çipte toplamaya odaklanır.

#### ML-KEM-1024 / Kyber-1024 (Artix-7)

| Tasarım | FPGA | LUT | FF | BRAM | DSP | Frekans (MHz) | Gecikme (KG / Enc / Dec) | Enc ATP (`kLUT·ms`) | Not |
|---|---|---:|---:|---:|---:|---:|---|---:|---|
| **Bu Çalışma (`PolyCrypto`, FIPS 203)** | Artix-7 `xc7a35t` | **10.942** | **2.487** | **5,0** | **9** | **100,0** *(~103,5)* | `1,40 / 1,67 / 2,29 ms` | `18,3` | Birleşik mikro-kod + izole `pub/sec` + zeroize + AXI/DMA + Formal SVA |
| Xing & Li (*IACR TCHES 2021*) | Artix-7 | 7.412 | 4.644 | 3 | 2 | 161,0 | `58,3 / 70,3 / 86,4 µs` | `0,52` | Kompakt çok-seviyeli Kyber-512/768/1024 |
| Dang, Mohajerani & Gaj (*IEEE TC 2023*) | Artix-7 | 11.884 | 10.380 | 15 | 8 | 210,0 | `40,6 / 55,5 / 218,3 µs` | `0,66` | Yüksek hızlı Kyber-1024 hızlandırıcısı |

#### ML-DSA-87 / Dilithium-5 (Artix-7)

| Tasarım | FPGA | LUT | FF | BRAM | DSP | Frekans (MHz) | Gecikme (KG / Sign / Ver) | Ver ATP (`kLUT·ms`) | Not |
|---|---|---:|---:|---:|---:|---:|---|---:|---|
| **Bu Çalışma (`ML_DSA_87`, FIPS 204)** | Artix-7 `xc7a35t` | **11.597** | **3.412** | **16,5** | **2** | **100,0** *(Kart ~104,4)* | `2,11 / 3,71* (~10,7 ort.) / 2,26 ms` | `26,2` | **2,6×–4,6× daha az LUT, 5×–15,5× daha az DSP**; Basys 3 + AXI/UART + Formal SVA |
| Zhao vd. (*IACR TCHES 2022*) | Artix-7 `xc7a200t` | 29.998 | 10.366 | 11 *(18Kb)* | 10 | 96,9 | `90 / 505 / 93 µs` | `2,79` | Bölümlü boru hatlı MDC NTT (Dilithium-5) |
| Land, Sasdrich & Güneysu (*CARDIS 2021*) | Artix-7 | 44.653 | 13.814 | 45 | 31 | 140,0 | `51,0 / 70,4 / 52,7 µs` | `2,35` | Paralel NTT çekirdeği (Dilithium-5) |
| Beckwith, Nguyen & Gaj (*ICFPT 2021*) | Artix-7 | 53.187 | 28.318 | 29 | 16 | — | Çok-seviyeli birleşik | — | Yüksek performanslı birleşik Dilithium-2/3/5 |

*\*ML-DSA-87 Sign gecikmesi 1 rejection iterasyonu için `3,71 ms` (akış I/O ve 8.192 çevrim otomatik zeroize dahil), FIPS 204 beklenen ortalama (~5,1 iterasyon, ek iterasyon başına +1,71 ms) için `~10,7 ms`'dir.*

### Formal Güvenlik Doğrulaması ve SoC Yazılım Katmanı

- **SymbiYosys Formal Kanıtları (`mode prove` + Z3):** [`PolyCrypto/formal/mlkem_wrapper.sby`](./PolyCrypto/formal/mlkem_wrapper.sby) ve [`ML_DSA_87/formal/mldsa87_wrapper.sby`](./ML_DSA_87/formal/mldsa87_wrapper.sby) dosyaları, `pub_out`/`sec_out` karşılıklı dışlamasını, sıfır-değer kapılamasını, `rng_fault` anlık kesmesini, yalnızca zeroize ile hata temizlemeyi ve AXI4-Lite gizli veri sızdırmazlığını tam k-tümevarım ile CI üzerinde matematiksel olarak kanıtlar.
- **SoC Bare-Metal C11 HAL ve 32-bit DMA Adaptörleri:** [`software/include/pqc_axi_hal.h`](./software/include/pqc_axi_hal.h) ([`software/README.md`](./software/README.md)) `gcc -std=c11 -Wall -Wextra -Werror -Wpedantic` altında doğrulanır ve [`axis_dma_32to8` / `axis_dma_8to32`](./PolyCrypto/rtl/axis_dma_adapter.v) ile 32-bit AXI DMA veri yollarına bağlanır.

### PQC Hybrid CNSA 2.0 Sistem Mimarisi

```mermaid
flowchart LR
    RNG["Harici TRNG / DRBG<br/>(rng_valid/data/fault)"] --> MLKEM["PolyCrypto<br/>ML-KEM-1024 Wrapper<br/>(FIPS 203 · BRAM Çekirdek)"]
    MLKEM -- "pub_out (ek / ct)" --> PUB["Açık I/O Veri Yolu"]
    MLKEM == "İzole 256-bit Gizli Anahtar Kanalı<br/>(ss dış bus'a hiç çıkmaz)" ==> KLOAD["key_stream_loader<br/>(Dahili 256-bit Anahtar)"]
    KLOAD --> AES["AES-256-GCM Çekirdeği<br/>(14 Turlu AES-256 + Radix-16 GHASH)"]
    PT["128-bit AXI-Stream<br/>AAD + Düz Metin / Şifreli Metin"] <--> AES
    Z["sys_zeroize / Watchdog"] -. "Paralel Sıfırlama" .-> MLKEM
    Z -. "Key / H / GHASH / Tag Silme" .-> AES
```

### Mühendislik Odağı

- Güç, Performans ve Alan (PPA) optimizasyonu
- Gecikme (Latency) ve İşlem Hacmi (Throughput) dengesi
- Boru Hattı (Pipelining) ve Paralel İşleme
- Donanım Kaynak Optimizasyonu (BRAM / DSP / LUT dengesi)
- Zamanlama Analizi ve Yerleşim/Yönlendirme (Place & Route)
- Döngü-Duyarlı Simülasyon ve Bağımsız Oracle Doğrulaması
- Modüler ve Ölçeklenebilir Mimari Tasarım

### Teknolojiler ve Araçlar

- **Donanım Tanımlama ve Doğrulama:** Verilog, SystemVerilog, SVA (Formal Özellikler)
- **EDA ve Formal Araçlar:** AMD Vivado, XSim, Icarus Verilog, Verilator, SymbiYosys (Yosys + Z3)
- **SoC ve Arayüzler:** AXI4-Lite, AXI4-Stream, 32-bit DMA Adaptörleri, USB-UART (`115.200 8N1`)
- **Hedef Platformlar:** FPGA (Artix-7 / Basys 3, Kintex-7)
- **Yazılım ve Referans Doğrulama:** C11 (Bare-Metal HAL), Python, OpenSSL 3.5+, NIST ACVP / KAT
- **Sürüm Kontrolü ve CI:** Git, GitHub, GitHub Actions (7 İşli Donanım ve Formal CI)

### Başlangıç (Kurulum)

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography

# 6 donanım çekirdeğinin tamamını tek komutla doğrula (Vivado XSim veya Icarus Verilog)
python scripts/verify_all.py

# Belirli çekirdekleri canlı OpenSSL 3.5+ zorunluluğuyla çalıştır
python scripts/verify_all.py --require-oracle --core ml-dsa-87 --core polycrypto
```

Her çekirdek klasörünün kendi `README.md` dosyasında sıfırdan kurulum, simülasyon, ACVP/oracle doğrulaması ve Vivado sentez/bitstream adımları yer almaktadır.

### Lisans, Güvenlik ve Atıf

Bu depo [Apache Lisansı 2.0](./LICENSE) ile lisanslanmıştır; `ChaCha20_Poly1305/` altındaki üçüncü parti BSD 2-Clause RTL atıfları için [NOTICE](./NOTICE), güvenlik politikası için [SECURITY.md](./SECURITY.md), katkı kuralları ve sürüm geçmişi için [CONTRIBUTING.md](./CONTRIBUTING.md), [CHANGELOG.md](./CHANGELOG.md) ve [CITATION.cff](./CITATION.cff) dosyalarına bakabilirsiniz.
