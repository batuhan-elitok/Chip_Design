# Chip Design & Computer Architecture

[![Chip Design Hardware CI](https://github.com/batuhan-elitok/Chip_Design/actions/workflows/ci.yml/badge.svg)](https://github.com/batuhan-elitok/Chip_Design/actions/workflows/ci.yml) [![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](./LICENSE)

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### About Me

I am a Computer Engineering student at Sakarya University of Applied Sciences (SUBÜ) and a management team member of the **SUBÜ ASIC — Chip Design and Edge Artificial Intelligence Community**.

My primary interests include digital hardware design, computer architecture, hardware security, post-quantum cryptography, and AI accelerators. I focus on developing efficient, modular, and scalable hardware architectures through practical engineering projects and technical research.

### Research & Development Areas

- FPGA & ASIC Design
- Digital Logic & RTL Design
- Computer and Processor Architectures
- Hardware Security & Post-Quantum Cryptography (PQC)
- Cryptographic Hardware Accelerators
- Neural Processing Units (NPU)
- Edge Artificial Intelligence
- Hardware-Software Co-Design
- Functional Verification & Timing Closure

### Projects

| Project | Description | Status |
|---|---|---|
| [ML-DSA-87 — Post-Quantum Digital Signature Core](./ML_DSA_87) | Post-quantum NIST FIPS 204 ML-DSA-87 (CNSA 2.0 / NIST Level 5) unified BRAM hardware core (KeyGen, Sign with hardware rejection loop, Verify, parallel zeroize) featuring a 2-DSP 4-stage Solinas multiplier, 0-DSP `Decompose`, 64-bit lane Keccak, Pure+Internal modes, production TRNG/channel-isolated wrapper, plus Basys 3 115,200-baud USB-UART board bitstream & PC demo client. | Published — Core + UART XSim (9/9), ACVP, OpenSSL 3.5+ & Basys 3 100 MHz Bitstream Verified (11,867 LUTs full board, 2 DSPs) |
| [PolyCrypto — ML-KEM-1024 Hardware Core](./PolyCrypto) | Post-quantum NIST FIPS 203 ML-KEM-1024 (CNSA 2.0 / AES-256 security level) unified BRAM hardware engine (KeyGen, Encaps, Decaps) with 4-stage Barrett pipeline, 64-bit lane Keccak, parallel leaf zeroization, and public/secret channel separation. | Published — XSim (10/10) & Basys 3 Post-Route Verified (10,942 LUTs @ 100 MHz) |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | End-to-end post-quantum hybrid CNSA 2.0 hardware system coupling `PolyCrypto` (`mlkem_secure_wrapper`) directly to `AES-256-GCM` over an isolated internal 256-bit secret key channel, plus Basys 3 115,200-baud USB-UART board wrapper & PC Python demo client. | Published — Core + UART XSim (14/14) & Basys 3 100 MHz Bitstream Verified (14,220 LUTs full board) |
| [AES-256-GCM Authenticated Encryption Core](./AES-256-GCM) | Compact iterative NIST FIPS 197 + SP 800-38D AES-256-GCM hardware engine (on-the-fly 14-round AES-256, Radix-16 GHASH, 128-bit AXI-Stream, constant-time tag verify, zeroize, and standalone + direct ML-KEM secret-key loader). | Published — OpenSSL 3.5.4, XSim & Basys 3 Post-Route Verified (2,476 LUTs @ 100 MHz) |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | Fully pipelined AES-128 encryption IP featuring a 20-stage datapath, AXI-Stream-style interface, pipelined key expansion, and FIFO-based flow control. | Published — XSim (4/4) & Kintex-7 OOC Post-Route Verified |
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | RFC 8439 FPGA authenticated encryption (AEAD) core with Basys 3 UART top-level wrapper, 11 Vivado testbenches, and Python golden model. | Published — XSim (11/11) & Basys 3 Full-System Verified (6,646 LUTs @ 75 MHz) |
| NPU Architecture | Modular neural processing architecture for hardware-accelerated AI inference. | In Development |
| Processor Architectures | Processor datapaths, control units, and instruction execution architectures. | Ongoing |

### Verified FPGA Post-Route PPA Summary (AMD Vivado 2025.2)

| Core / System | Target FPGA | Slice LUTs | Slice FFs | BRAM Tiles | DSP48E1 | Est. Fmax / Clock | Verification |
|---|---|---:|---:|---:|---:|---|---|
| [ML-DSA-87 (FIPS 204 Wrapper)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11,611** (55.82%) | **3,346** (8.04%) | **16.5** | **2** | 100 MHz closed (`WNS +0.045 ns`, 0.292 W) | XSim 9/9 · ACVP · OpenSSL 3.5+ · C Exhaustive |
| [ML-DSA-87 (Board+UART Bitstream)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11,867** (57.05%) | **3,551** (8.54%) | **16.5** | **2** | 100 MHz closed (`WNS +0.033 ns`, 0.327 W) | UART XSim 9/9 · Bitstream 0 DRC |
| [PolyCrypto (`ML-KEM-1024`)](./PolyCrypto) | Basys 3 (`xc7a35t`) | **10,942** (52.61%) | **2,487** (5.98%) | **5.0** | **9** | 100 MHz closed (~103.5 MHz, 0.264 W) | XSim 10/10 · OpenSSL 3.5.4 · ACVP |
| [PQC Hybrid CNSA 2.0 (Board+UART)](./PQC_Hybrid_CNSA2) | Basys 3 (`xc7a35t`) | **14,220** (68.37%) | **6,563** (15.78%) | **9.5** | **9** | 100 MHz closed (`WNS +0.087 ns`, 0.295 W) | Core + UART XSim 14/14 · Bitstream 0 DRC |
| [AES-256-GCM](./AES-256-GCM) | Basys 3 (`xc7a35t`) | **2,476** (11.90%) | **3,046** (7.32%) | **4.5** | **0** | 100 MHz closed (~112.2 MHz) | XSim · OpenSSL 3.5.4 · NIST KAT |
| [ChaCha20-Poly1305 (Full Sys)](./ChaCha20_Poly1305) | Basys 3 (`xc7a35t`) | **6,646** (31.95%) | **5,295** (12.73%) | **0.0** | **16** | 75 MHz closed (Core ~84.5 MHz) | XSim 11/11 · Golden Model 6/6 |
| [AES-128 Pipelined](./AES-128-Pipelined-Hardware-Accelerator) | Kintex-7 (`xc7k70t`) | **2,493** (6.08%) | **4,272** (5.21%) | **52.0** | **0** | 100 MHz closed (~183.2 MHz) | XSim 4/4 · 12.8 Gbit/s peak |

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

- **Hardware Description:** Verilog, SystemVerilog, RTL Design
- **Electronic Design Automation:** AMD Vivado, XSim, Icarus Verilog, Verilator
- **Target Platforms:** FPGA (Artix-7 / Basys 3, Kintex-7)
- **Programming & Verification:** C, Python, OpenSSL 3.5+
- **Version Control:** Git, GitHub

### Getting Started

```bash
git clone https://github.com/batuhan-elitok/Chip_Design.git
cd Chip_Design
```

Each project folder contains its own setup, simulation, and synthesis instructions in its `README.md`.

### SUBÜ ASIC

As a management team member of **SUBÜ ASIC**, I contribute to technical research, educational activities, community development, and engineering projects in chip design and edge artificial intelligence.

### License & Security

This repository is licensed under the [Apache License 2.0](./LICENSE) — see [NOTICE](./NOTICE) for third-party BSD 2-Clause RTL attributions under `ChaCha20_Poly1305/`. For cryptographic scope and vulnerability reporting, see [SECURITY.md](./SECURITY.md).

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Hakkımda

Sakarya Uygulamalı Bilimler Üniversitesi (SUBÜ) Bilgisayar Mühendisliği öğrencisi ve **SUBÜ ASIC — Çip Tasarımı ve Uç Yapay Zeka Topluluğu** yönetim ekibi üyesiyim.

Başlıca çalışma alanlarım sayısal donanım tasarımı, bilgisayar mimarisi, donanım güvenliği, kuantum-sonrası kriptografi ve yapay zeka hızlandırıcılarıdır. Uygulamalı mühendislik projeleri ve teknik araştırmalar aracılığıyla verimli, modüler ve ölçeklenebilir donanım mimarileri geliştirmeye odaklanıyorum.

### Araştırma ve Geliştirme Alanları

- FPGA ve ASIC Tasarımı
- Sayısal Mantık ve RTL Tasarımı
- Bilgisayar ve İşlemci Mimarileri
- Donanım Güvenliği ve Kuantum-Sonrası Kriptografi (PQC)
- Kriptografik Donanım Hızlandırıcıları
- Sinir Ağı İşleme Birimleri (NPU)
- Uç Yapay Zeka (Edge AI)
- Donanım-Yazılım Ortak Tasarımı (Co-Design)
- Fonksiyonel Doğrulama ve Zamanlama Kapanışı (Timing Closure)

### Projeler

| Proje | Açıklama | Durum |
|---|---|---|
| [ML-DSA-87 — Kuantum-Sonrası Dijital İmza Çekirdeği](./ML_DSA_87) | Kuantum-sonrası NIST FIPS 204 ML-DSA-87 (CNSA 2.0 / NIST Seviye 5) birleşik BRAM donanım çekirdeği (KeyGen, donanım rejection döngülü Sign, Verify, paralel zeroize); 2-DSP 4 aşamalı Solinas çarpıcı, 0-DSP `Decompose`, 64-bit lane Keccak, Pure+Internal modlar, üretim TRNG/kanal-izole sarmalayıcısı + Basys 3 115.200 baud USB-UART kart bitstream'i ve PC demo istemcisi ile. | Yayında — Çekirdek + UART XSim (9/9), ACVP, OpenSSL 3.5+ ve Basys 3 100 MHz Bitstream Doğrulandı (11.867 LUT tam kart, 2 DSP) |
| [PolyCrypto — ML-KEM-1024 Donanım Çekirdeği](./PolyCrypto) | Kuantum-sonrası NIST FIPS 203 ML-KEM-1024 (CNSA 2.0 / AES-256 güvenlik seviyesi) birleşik BRAM donanım motoru (KeyGen, Encaps, Decaps); 4 aşamalı Barrett pipeline, 64-bit lane Keccak, paralel bellek silme ve açık/gizli kanal ayrımı ile. | Yayında — XSim (10/10) ve Basys 3 Post-Route Doğrulandı (10.942 LUT @ 100 MHz) |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | `PolyCrypto` (`mlkem_secure_wrapper`) ile `AES-256-GCM` çekirdeğini izole dahili 256-bit gizli anahtar kanalıyla birleştiren uçtan uca CNSA 2.0 donanım sistemi + Basys 3 115.200 baud USB-UART kart sarmalayıcısı ve PC Python demo istemcisi. | Yayında — Çekirdek + UART XSim (14/14) ve Basys 3 100 MHz Bitstream Doğrulandı (14.220 LUT tam kart) |
| [AES-256-GCM Kimlik Doğrulamalı Şifreleme Çekirdeği](./AES-256-GCM) | Kompakt iteratif NIST FIPS 197 + SP 800-38D AES-256-GCM donanım motoru (on-the-fly 14 turlu AES-256, Radix-16 GHASH, 128-bit AXI-Stream, sabit-zamanlı Tag doğrulama, `zeroize` ve Standalone + doğrudan ML-KEM gizli anahtar yükleyici). | Yayında — OpenSSL 3.5.4, XSim ve Basys 3 Post-Route Doğrulandı (2.476 LUT @ 100 MHz) |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | 20 aşamalı veri yolu, AXI-Stream benzeri arayüz, pipelined anahtar genişletme ve FIFO tabanlı akış kontrolüne sahip AES-128 şifreleme IP'si. | Yayında — XSim (4/4) ve Kintex-7 OOC Post-Route Doğrulandı |
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | RFC 8439 FPGA kimlik doğrulamalı şifreleme (AEAD) çekirdeği; Basys 3 UART üst modülü, 11 Vivado testbench'i ve bağımsız Python referans modeli ile. | Yayında — XSim (11/11) ve Basys 3 Tam Sistem Doğrulandı (6.646 LUT @ 75 MHz) |
| NPU Mimarisi | Donanım hızlandırmalı yapay zeka çıkarımı için modüler sinir ağı işleme mimarisi. | Geliştirme Aşamasında |
| İşlemci Mimarileri | İşlemci veri yolları, kontrol birimleri ve komut yürütme mimarileri. | Devam Ediyor |

### Doğrulanmış FPGA Post-Route PPA Karşılaştırması (AMD Vivado 2025.2)

| Çekirdek / Sistem | Hedef FPGA | Slice LUT | Slice FF | BRAM | DSP48E1 | Saat / Tahmini Fmax | Doğrulama |
|---|---|---:|---:|---:|---:|---|---|
| [ML-DSA-87 (FIPS 204 Wrapper)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11.611** (%55,82) | **3.346** (%8,04) | **16,5** | **2** | 100 MHz kapalı (`WNS +0,045 ns`, 0,292 W) | XSim 9/9 · ACVP · OpenSSL 3.5+ · C Exhaustive |
| [ML-DSA-87 (Kart+UART Bitstream)](./ML_DSA_87) | Basys 3 (`xc7a35t`) | **11.867** (%57,05) | **3.551** (%8,54) | **16,5** | **2** | 100 MHz kapalı (`WNS +0,033 ns`, 0,327 W) | UART XSim 9/9 · Bitstream 0 DRC |
| [PolyCrypto (`ML-KEM-1024`)](./PolyCrypto) | Basys 3 (`xc7a35t`) | **10.942** (%52,61) | **2.487** (%5,98) | **5,0** | **9** | 100 MHz kapalı (~103,5 MHz, 0,264 W) | XSim 10/10 · OpenSSL 3.5.4 · ACVP |
| [PQC Hybrid CNSA 2.0 (Kart+UART)](./PQC_Hybrid_CNSA2) | Basys 3 (`xc7a35t`) | **14.220** (%68,37) | **6.563** (%15,78) | **9,5** | **9** | 100 MHz kapalı (`WNS +0,087 ns`, 0,295 W) | Çekirdek + UART XSim 14/14 · Bitstream 0 DRC |
| [AES-256-GCM](./AES-256-GCM) | Basys 3 (`xc7a35t`) | **2.476** (%11,90) | **3.046** (%7,32) | **4,5** | **0** | 100 MHz kapalı (~112,2 MHz) | XSim · OpenSSL 3.5.4 · NIST KAT |
| [ChaCha20-Poly1305 (Tam Sistem)](./ChaCha20_Poly1305) | Basys 3 (`xc7a35t`) | **6.646** (%31,95) | **5.295** (%12,73) | **0,0** | **16** | 75 MHz kapalı (Core ~84,5 MHz) | XSim 11/11 · Golden Model 6/6 |
| [AES-128 Pipelined](./AES-128-Pipelined-Hardware-Accelerator) | Kintex-7 (`xc7k70t`) | **2.493** (%6,08) | **4.272** (%5,21) | **52,0** | **0** | 100 MHz kapalı (~183,2 MHz) | XSim 4/4 · 12,8 Gbit/s tepe |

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

- **Donanım Tanımlama:** Verilog, SystemVerilog, RTL Tasarımı
- **EDA Araçları:** AMD Vivado, XSim, Icarus Verilog, Verilator
- **Hedef Platformlar:** FPGA (Artix-7 / Basys 3, Kintex-7)
- **Yazılım ve Doğrulama:** C, Python, OpenSSL 3.5+
- **Sürüm Kontrolü:** Git, GitHub

### Başlangıç (Kurulum)

```bash
git clone https://github.com/batuhan-elitok/Chip_Design.git
cd Chip_Design
```

Her proje klasörünün kendi `README.md` dosyasında sıfırdan kurulum, simülasyon ve Vivado sentez adımları yer almaktadır.

### SUBÜ ASIC

**SUBÜ ASIC** yönetim ekibi üyesi olarak çip tasarımı ve uç yapay zeka alanlarında teknik araştırmalara, eğitim faaliyetlerine, topluluk gelişimine ve mühendislik projelerine katkı sağlıyorum.

### Lisans ve Güvenlik

Bu depo [Apache Lisansı 2.0](./LICENSE) ile lisanslanmıştır; `ChaCha20_Poly1305/` altındaki üçüncü parti BSD 2-Clause RTL atıfları için [NOTICE](./NOTICE), güvenlik kapsamı ve bildirim politikası için [SECURITY.md](./SECURITY.md) dosyasına bakabilirsiniz.
