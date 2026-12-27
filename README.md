# Chip Design & Computer Architecture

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
| [PolyCrypto — ML-KEM-1024 Hardware Core](./PolyCrypto) | Post-quantum NIST FIPS 203 ML-KEM-1024 (CNSA 2.0 / AES-256 security level) unified BRAM hardware engine (KeyGen, Encaps, Decaps) with parallel leaf zeroization and public/secret channel separation. | Published — XSim & Basys 3 Post-Route Verified |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | End-to-end post-quantum hybrid CNSA 2.0 hardware system coupling `PolyCrypto` (`mlkem_secure_wrapper`) directly to `AES-256-GCM` over an isolated internal 256-bit secret key channel with system-wide zeroization. | Published — End-to-End XSim (7/7) & Basys 3 Post-Route Verified (14,780 LUTs / 71.06%) |
| [AES-256-GCM Authenticated Encryption Core](./AES-256-GCM) | Compact iterative NIST FIPS 197 + SP 800-38D AES-256-GCM hardware engine (on-the-fly 14-round AES-256, Radix-16 GHASH, 128-bit AXI-Stream, constant-time tag verify, zeroize, and standalone + direct ML-KEM secret-key loader). | Published — OpenSSL 3.5.4, XSim & Basys 3 Post-Route Verified (2,476 LUTs @ 100 MHz) |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | Fully pipelined AES-128 encryption IP featuring a 20-stage datapath, AXI-Stream-style interface, pipelined key expansion, and FIFO-based flow control. | Published — XSim (4/4) & Kintex-7 OOC Post-Route Verified |
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | FPGA-based authenticated encryption (AEAD) hardware implementation. | Published |
| NPU Architecture | Modular neural processing architecture for hardware-accelerated AI inference. | In Development |
| Processor Architectures | Processor datapaths, control units, and instruction execution architectures. | Ongoing |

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

### License

This repository is licensed under the [MIT License](./LICENSE).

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
| [PolyCrypto — ML-KEM-1024 Donanım Çekirdeği](./PolyCrypto) | Kuantum-sonrası NIST FIPS 203 ML-KEM-1024 (CNSA 2.0 / AES-256 güvenlik seviyesi) birleşik BRAM donanım motoru (KeyGen, Encaps, Decaps); paralel alt-birim bellek silme ve açık/gizli çıkış kanalı ayrımı ile. | Yayında — XSim ve Basys 3 Post-Route Doğrulandı |
| [PQC Hybrid CNSA 2.0 (`ML-KEM-1024 + AES-256-GCM`)](./PQC_Hybrid_CNSA2) | `PolyCrypto` (`mlkem_secure_wrapper`) ile `AES-256-GCM` çekirdeğini dış bus'a çıkmayan dahili 256-bit gizli anahtar kanalı ve sistem geneli `sys_zeroize` ile birleştiren uçtan uca kuantum dayanıklı CNSA 2.0 donanım sistemi. | Yayında — Uçtan Uca XSim (7/7) ve Basys 3 Post-Route Doğrulandı (14.780 LUT / %71,06) |
| [AES-256-GCM Kimlik Doğrulamalı Şifreleme Çekirdeği](./AES-256-GCM) | Kompakt iteratif NIST FIPS 197 + SP 800-38D AES-256-GCM donanım motoru (on-the-fly 14 turlu AES-256, Radix-16 GHASH, 128-bit AXI-Stream, sabit-zamanlı Tag doğrulama, `zeroize` ve Standalone + doğrudan ML-KEM gizli anahtar yükleyici). | Yayında — OpenSSL 3.5.4, XSim ve Basys 3 Post-Route Doğrulandı (2.476 LUT @ 100 MHz) |
| [AES-128 Pipelined Hardware Accelerator](./AES-128-Pipelined-Hardware-Accelerator) | 20 aşamalı veri yolu, AXI-Stream benzeri arayüz, pipelined anahtar genişletme ve FIFO tabanlı akış kontrolüne sahip AES-128 şifreleme IP'si. | Yayında — XSim (4/4) ve Kintex-7 OOC Post-Route Doğrulandı |
| [ChaCha20-Poly1305](./ChaCha20_Poly1305) | FPGA tabanlı kimlik doğrulamalı şifreleme (AEAD) donanım tasarımı. | Yayında |
| NPU Mimarisi | Donanım hızlandırmalı yapay zeka çıkarımı için modüler sinir ağı işleme mimarisi. | Geliştirme Aşamasında |
| İşlemci Mimarileri | İşlemci veri yolları, kontrol birimleri ve komut yürütme mimarileri. | Devam Ediyor |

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

### Lisans

Bu depo [MIT Lisansı](./LICENSE) ile lisanslanmıştır.
