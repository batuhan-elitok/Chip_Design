# PolyCrypto — Post-Quantum ML-KEM-1024 Hardware Core (FIPS 203 / CNSA 2.0)

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

**PolyCrypto** is a synthesizable Verilog RTL hardware implementation of the NIST **FIPS 203 ML-KEM-1024** (CNSA 2.0 / AES-256 equivalent security) post-quantum Key Encapsulation Mechanism (KEM). It executes all three KEM operations (**KeyGen**, **Encaps**, **Decaps**) on a single shared datapath driven by a 392-instruction static microcode ROM and synchronous True Dual-Port Block RAMs, verified end-to-end against **OpenSSL 3.5.4**, **Vivado 2025.2 XSim** (12/12 testbenches), **SymbiYosys formal k-induction proofs**, and **Basys 3 (`xc7a35tcpg236-1`)** post-route synthesis.

### Key Architecture & Features

```mermaid
flowchart LR
    IN["in_* (ek / dk / ct)\n+ RNG (d||z, m)"] --> WRAP["mlkem_secure_wrapper\n(Watchdog + Channel Split)"]
    WRAP --> CORE["mlkem_unified_core\n(392-instr ROM + Registered FSM)"]
    CORE <--> BRAM["Synchronous TDP BRAMs\nbytes_ram (8KB) + polys_ram (2048x24b)"]
    CORE <--> ENG["5 Shared Leaf Engines\nKeccak (64b lane) · Sampler\nNTT · K=4 Dot (4-stg Barrett) · Codec"]
    WRAP -- "pub_out_* (ek, ct)" --> PUB["Public Bus"]
    WRAP == "sec_out_* (dk, ss)" ==> SEC["Isolated Secret Channel"]
```

- **Standard:** NIST FIPS 203 **ML-KEM-1024** ($n=256$, $q=3329$, $k=4$, $\eta_1=\eta_2=2$, $d_u=11$, $d_v=5$; `ek=1568 B`, `dk=3168 B`, `ct=1568 B`, `ss=32 B`).
- **Unified Microcoded Controller (`rtl/mlkem_unified_core.v` + `rtl/mlkem_unified_rom.v`):**
  - One shared physical instance of **Keccak-f[1600]** (`SHA3-256`, `SHA3-512`, `SHAKE128`, `SHAKE256`), **Sampler** (`SampleNTT` + `CBD2`), **NTT/INTT**, **K=4 NTT Dot-Product**, and **Codec** (`Compress/Decompress`, `Encode/Decode`).
  - 392 static 60-bit instructions (`KeyGen: 120`, `Encaps: 125`, `Decaps: 147`).
  - Constant-schedule Decapsulation with full 1568-byte XOR/OR compare and branchless 32-byte masked implicit rejection (`228,824` cycles / ~2.29 ms @ 100 MHz for both valid and altered ciphertexts).
- **Synchronous True Dual-Port BRAM (`rtl/dp_bram_sync.v`):**
  - `bytes_ram`: 8192 × 8-bit TDP BRAM (`2× RAMB36E1`).
  - `polys_ram`: 2048 × 24-bit `{odd, even}` packed TDP BRAM (`1× RAMB36E1 + 1× RAMB18E1`).
  - `ntt_core/ram` & `ntt_dot_core/ram`: 256 × 12-bit TDP BRAM (`2× RAMB18E1`).
  - Parallel parent + leaf `RESET_SCRUB=1` zeroization after every transaction, abort, or reset.
- **Security Wrapper (`rtl/mlkem_secure_wrapper.v`):**
  - Physically separates public outputs (`ek`, `ct` → `pub_out_*`) from secret outputs (`dk`, `ss` → `sec_out_*`, ready to feed an internal AES-256-GCM or ChaCha20-Poly1305 engine directly).
  - Dedicated production entropy port (`rng_valid/ready/data/fault` when `TEST_DETERMINISTIC=0`) and `LOAD_TIMEOUT` watchdog auto-abort/wipe on truncated frames.
- **SoC Integration Wrapper (`rtl/mlkem_axi_wrapper.v`), 32-bit DMA Adapters & Formal Proof:**
  - Standard **AXI4-Lite** control/status/IRQ/zeroize slave (`VERSION=0x02031024`) paired with three 8-bit **AXI4-Stream** channels (`s_axis_in`, public `m_axis_pub`, isolated secret `m_axis_sec`), 32-bit↔8-bit `tkeep`/`tlast` DMA adapters (`rtl/axis_dma_adapter.v`), C11 HAL ([`software/include/pqc_axi_hal.h`](../software/include/pqc_axi_hal.h)), and SymbiYosys k-induction proof (`formal/mlkem_wrapper.sby`).

### Measured Results (Vivado 2025.2, Basys 3 `xc7a35tcpg236-1` Post-Route @ 100 MHz)

| Metric | Measured Value | Basys 3 Capacity |
|---|---:|---:|
| Slice LUTs | **10,942** (10,814 logic + 128 DistRAM) | 20,800 (52.61%) |
| Slice Flip-Flops | **2,487** (0 latches) | 41,600 (5.98%) |
| Block RAM Tiles | **5.0** (3× `RAMB36E1` + 4× `RAMB18E1`) | 50 (10.00%) |
| DSP48E1 | **9** | 90 (10.00%) |
| Total On-Chip Power (@ 100 MHz) | **0.264 W** (0.195 W dynamic) | — |
| Post-Route Timing (`10.000 ns` / 100 MHz) | **100 MHz closed** (`WNS +0.336 ns`, `WHS +0.159 ns`, Est. Fmax `~103.5 MHz`) | 0 failing / 8,717 endpoints |
| XSim Latency (`KeyGen / Encaps / Decaps`) | **140,012 / 167,445 / 228,824 cycles** (`1.40 / 1.67 / 2.29 ms` @ 100 MHz) | Equal-cycle implicit rejection |

Full post-route report: [reports/fpga_basys3_mlkem1024_postroute.txt](reports/fpga_basys3_mlkem1024_postroute.txt).

### Repository Layout

```text
rtl/       Synthesizable Verilog RTL (mlkem_axi_wrapper, axis_dma_adapter, mlkem_secure_wrapper, mlkem_unified_core, dp_bram_sync, leaf engines)
formal/    SymbiYosys k-induction security proof harness (mlkem_wrapper.sby)
model/     Python FIPS 203 ML-KEM-1024 reference & cycle/schedule models
tb/        12 SystemVerilog testbenches + OpenSSL 3.5+ golden vectors
tests/     C exhaustive arithmetic (83.5M checks), OpenSSL oracle, ACVP-style conformance & unit tests
scripts/   ROM/vector generators, unified verification runner (run_checks.py), Vivado OOC synthesis Tcl
reports/   Vivado Basys 3 post-route summary and regression logs
docs/      Architecture, interface specifications, roadmap, and audit notes
```

### Quick Start & Verification

#### Prerequisites
- **Python 3.9+**, **GCC/Clang**
- **OpenSSL 3.5+** (for live `ML-KEM-1024` differential verification)
- **AMD Vivado / XSim** (or **Icarus Verilog** `iverilog`/`vvp`) for RTL simulation

#### 1. Clone and Run Full Verification (C + Python + OpenSSL + All 12 RTL Testbenches)

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/PolyCrypto
python scripts/run_checks.py --require-rtl --require-oracle
```

To run a single RTL testbench quickly (e.g. the security wrapper):

```bash
python scripts/run_checks.py --rtl-only --bench tb_secure_wrapper
```

#### 2. Out-of-Context Synthesis & Place-and-Route (Vivado)

```bash
vivado -mode batch -source scripts/synth_mlkem1024.tcl -tclargs xc7a35tcpg236-1 10.0
```

> **Security Notice:** This core is an active engineering prototype. Physical side-channel hardening (DPA/EM masking), certified TRNG integration, and formal FIPS 203/ACVP lab certification are required before production deployment with real keys.

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

**PolyCrypto**, NIST **FIPS 203 ML-KEM-1024** (CNSA 2.0 / AES-256 güvenlik seviyesi) kuantum-sonrası Anahtar Kapsülleme Mekanizması'nın (KEM) sentezlenebilir Verilog RTL donanım gerçeklemesidir. Üç KEM işleminin tamamını (**KeyGen**, **Encaps**, **Decaps**) 392 komutluk statik bir mikro-kod ROM'u ve senkron True Dual-Port Block RAM'ler üzerinde tek bir paylaşımlı veri yolunda çalıştırır. Tasarım **OpenSSL 3.5.4**, **Vivado 2025.2 XSim** (12/12 testbench), **SymbiYosys formal kanıtları** ve **Basys 3 (`xc7a35tcpg236-1`)** Post-Route sentez sonuçlarıyla uçtan uca doğrulanmıştır.

### Mimari ve Temel Özellikler

```mermaid
flowchart LR
    IN["in_* (ek / dk / ct)\n+ RNG (d||z, m)"] --> WRAP["mlkem_secure_wrapper\n(Watchdog + Kanal Ayrımı)"]
    WRAP --> CORE["mlkem_unified_core\n(392 Komutlu ROM + Kayıtlı FSM)"]
    CORE <--> BRAM["Senkron TDP BRAM Bankaları\nbytes_ram (8KB) + polys_ram (2048x24b)"]
    CORE <--> ENG["5 Paylaşımlı Alt Motor\nKeccak (64b lane) · Sampler\nNTT · K=4 Dot (4-aşama Barrett) · Codec"]
    WRAP -- "pub_out_* (ek, ct)" --> PUB["Açık Veri Yolu"]
    WRAP == "sec_out_* (dk, ss)" ==> SEC["İzole Gizli Kanal"]
```

- **Standart:** NIST FIPS 203 **ML-KEM-1024** ($n=256$, $q=3329$, $k=4$, $\eta_1=\eta_2=2$, $d_u=11$, $d_v=5$; `ek=1568 B`, `dk=3168 B`, `ct=1568 B`, `ss=32 B`).
- **Birleşik Mikro-Kodlu Kontrolcü (`rtl/mlkem_unified_core.v` + `rtl/mlkem_unified_rom.v`):**
  - 5 temel hesaplama motorunu tek fiziksel örnekte paylaşır: **Keccak-f[1600]** (`SHA3-256/512`, `SHAKE128/256`), **Sampler** (`SampleNTT` + `CBD2`), **NTT/INTT**, **K=4 NTT Dot-Product** ve **Codec** (`Compress/Decompress`, `Encode/Decode`).
  - 392 adet 60-bit statik mikro-komut (`KeyGen: 120`, `Encaps: 125`, `Decaps: 147`).
  - Sabit zamanlamalı Decapsulation: tam 1568 byte erken çıkışsız XOR/OR karşılaştırma ve dallanmasız 32 byte maskeli *implicit rejection* (geçerli ve kurcalanmış ciphertext için birebir aynı **`228.824` clock** / ~2,29 ms @ 100 MHz).
- **Senkron True Dual-Port BRAM (`rtl/dp_bram_sync.v`):**
  - `bytes_ram`: 8192 × 8-bit TDP BRAM (`2× RAMB36E1`).
  - `polys_ram`: 2048 × 24-bit `{tek, çift}` paketli TDP BRAM (`1× RAMB36E1 + 1× RAMB18E1`).
  - `ntt_core/ram` ve `ntt_dot_core/ram`: 256 × 12-bit TDP BRAM (`2× RAMB18E1`).
  - Her işlem, iptal (`abort`) veya reset sonrasında üst bellek + tüm alt birim RAM/kayıtlarını paralel sıfırlayan `RESET_SCRUB=1` mekanizması.
- **Güvenlik Sarmalayıcısı (`rtl/mlkem_secure_wrapper.v`):**
  - Açık çıktılar (`ek`, `ct` → `pub_out_*`) ile gizli çıktıları (`dk`, `ss` → `sec_out_*`) fiziksel olarak ayırır; `sec_out_*` hattı dahili **AES-256-GCM** veya **ChaCha20-Poly1305** motorlarına doğrudan bağlanmaya hazırdır.
  - Üretim modu entropi arayüzü (`TEST_DETERMINISTIC=0` iken `rng_valid/ready/data/fault`) ve eksik/kesik çerçeve kilitlenmesini önleyen `LOAD_TIMEOUT` watchdog otomatik silme mekanizması.
- **SoC Entegrasyon Sarmalayıcısı (`rtl/mlkem_axi_wrapper.v`), 32-bit DMA Adaptörleri ve Formal Kanıt:**
  - Standart **AXI4-Lite** kontrol/durum/IRQ/zeroize arayüzü (`VERSION=0x02031024`), üç adet 8-bit **AXI4-Stream** kanalı (`s_axis_in`, açık `m_axis_pub`, izole gizli `m_axis_sec`), 32-bit↔8-bit `tkeep`/`tlast` DMA adaptörleri (`rtl/axis_dma_adapter.v`), C11 HAL ([`software/include/pqc_axi_hal.h`](../software/include/pqc_axi_hal.h)) ve SymbiYosys formal kanıtı (`formal/mlkem_wrapper.sby`).

### Ölçülen Sonuçlar (Vivado 2025.2, Basys 3 `xc7a35tcpg236-1` Post-Route @ 100 MHz)

| Metrik | Ölçülen Değer | Basys 3 Kapasitesi |
|---|---:|---:|
| Slice LUT | **10.942** (10.814 logic + 128 DistRAM) | 20.800 (%52,61) |
| Slice Flip-Flop | **2.487** (0 latch) | 41.600 (%5,98) |
| Block RAM Tile | **5,0** (3× `RAMB36E1` + 4× `RAMB18E1`) | 50 (%10,00) |
| DSP48E1 | **9** | 90 (%10,00) |
| Toplam Çip İçi Güç (@ 100 MHz) | **0,264 W** (0,195 W dinamik) | — |
| Post-Route Zamanlama (`10,000 ns` / 100 MHz) | **100 MHz kapalı** (`WNS +0,336 ns`, `WHS +0,159 ns`, Tahmini Fmax `~103,5 MHz`) | 0 ihlal / 8.717 uç nokta |
| XSim Süreleri (`KeyGen / Encaps / Decaps`) | **140.012 / 167.445 / 228.824 clock** (`1,40 / 1,67 / 2,29 ms` @ 100 MHz) | Birebir eşit cycle implicit rejection |

Tam Post-Route raporu: [reports/fpga_basys3_mlkem1024_postroute.txt](reports/fpga_basys3_mlkem1024_postroute.txt).

### Klasör Yapısı

```text
rtl/       Sentezlenebilir Verilog RTL (mlkem_axi_wrapper, axis_dma_adapter, mlkem_secure_wrapper, mlkem_unified_core, dp_bram_sync, alt birimler)
formal/    SymbiYosys formal k-tümevarım güvenlik kanıtı (mlkem_wrapper.sby)
model/     Python FIPS 203 ML-KEM-1024 referans ve döngü/zamanlama modelleri
tb/        12 adet SystemVerilog testbench + OpenSSL 3.5+ altın vektörleri
tests/     C kapsamlı aritmetik (83,5M karşılaştırma), OpenSSL oracle, ACVP uyumluluk ve birim testleri
scripts/   ROM/vektör üreticileri, birleşik test koşucusu (run_checks.py), Vivado OOC sentez Tcl betiği
reports/   Vivado Basys 3 Post-Route özeti ve regresyon günlükleri
docs/      Mimari, arayüz sözleşmeleri, yol haritası ve denetim notları
```

### Kurulum ve Doğrulama

#### Gereksinimler
- **Python 3.9+**, **GCC/Clang**
- **OpenSSL 3.5+** (canlı `ML-KEM-1024` diferansiyel doğrulama için)
- **AMD Vivado / XSim** (veya **Icarus Verilog** `iverilog`/`vvp`)

#### 1. Projeyi İndir ve Tüm Testleri Çalıştır (C + Python + OpenSSL + 12 RTL Testbench)

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/PolyCrypto
python scripts/run_checks.py --require-rtl --require-oracle
```

Tek bir RTL testbench'ini hızlı çalıştırmak için (ör. güvenlik sarmalayıcısı):

```bash
python scripts/run_checks.py --rtl-only --bench tb_secure_wrapper
```

#### 2. Vivado Out-of-Context Sentez ve Place & Route (Basys 3)

```bash
vivado -mode batch -source scripts/synth_mlkem1024.tcl -tclargs xc7a35tcpg236-1 10.0
```

> **Güvenlik Notu:** Bu çekirdek aktif bir mühendislik prototipidir. Gerçek üretim anahtarlarıyla kullanılmadan önce fiziksel yan kanal koruması (DPA/EM maskeleme), onaylı TRNG entegrasyonu ve resmi laboratuvar sertifikasyonu tamamlanmalıdır.
