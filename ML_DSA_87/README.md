# ML-DSA-87 — NIST FIPS 204 Post-Quantum Digital Signature Hardware Core

[![Hardware Cryptography CI](https://github.com/batuhan-elitok/Hardware-Cryptography/actions/workflows/ci.yml/badge.svg)](https://github.com/batuhan-elitok/Hardware-Cryptography/actions/workflows/ci.yml) [![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](../LICENSE) [![Standard](https://img.shields.io/badge/NIST-FIPS_204_ML--DSA--87-0A66C2.svg)](#english) [![Security](https://img.shields.io/badge/CNSA_2.0-Level_5-1B7F3A.svg)](#english)

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

**ML-DSA-87** (formerly CRYSTALS-Dilithium, NIST Security Category 5) completes the **NSA CNSA 2.0** cryptographic hardware triad alongside [`PolyCrypto` (ML-KEM-1024)](../PolyCrypto) and [`AES-256-GCM`](../AES-256-GCM).

This project implements a complete, synthesis-ready **NIST FIPS 204 `ML-DSA-87`** hardware core (`KeyGen`, `Sign` with full hardware rejection loop, `Verify`, and parallel `Zeroize`) targeting the **Digilent Basys 3 (`xc7a35tcpg236-1`) FPGA at 100 MHz** — verified byte-for-byte against **OpenSSL 3.5.4**, a pure Python FIPS 204 golden model, exhaustive C 23-bit arithmetic proofs, and **10/10 Vivado XSim & Icarus Verilog RTL testbenches**.

### Key Architectural Highlights

- **Ultra-Compact 2-DSP Pipelined Solinas Multiplier ($q = 2^{23} - 2^{13} + 1$):** Exploits $2^{23} \equiv 2^{13} - 1 \pmod q$ in a 4-stage canonical pipeline using only **2 DSP48E1 slices** (zero Montgomery conversion overhead, direct $[0, q-1]$ output).
- **Zero-DSP, Division-Free `Decompose` & `Power2Round`:** Exploits $2\gamma_2 = 523{,}776 = 2^{19} - 2^9$ for shift-add `Decompose`, exhaustively proven across all **8,380,417 / 8,380,417** residues in C.
- **Unified Synchronous TDP BRAM Architecture:** UG901 `WRITE_FIRST` `poly_mem` (`16384 × 24-bit`, 64 polynomial slots, 12 BRAM36) + `byte_mem` (`16384 × 8-bit`, 16 KB, 4 BRAM36). Streams matrix $\hat{A}$ (`8×7`) on-the-fly while caching $\hat{s}_1, \hat{s}_2, \hat{t}_0$ across signing rejection iterations ($\kappa = 0, 7, 14, \dots$).
- **64-bit Lane-Buffered `keccak_sponge`:** Eliminates 1600-bit dynamic byte muxing; supports `SHAKE128/256` and infinite XOF streaming with 1-cycle synchronous `abort` zeroization.
- **Pure + Internal FIPS 204 Modes:** Supports both **Pure ML-DSA** (`0x00 || len(ctx) || ctx || M`, OpenSSL 3.5+ default with arbitrary 0–255 B context strings) and **Internal ML-DSA** (FIPS 204 ACVP `message-encoding:0`), plus both **Hedged** (TRNG) and **Deterministic** signing.
- **Production Security Wrapper (`mldsa87_secure_wrapper`) & SoC AXI Wrapper (`mldsa87_axi_wrapper`):** Default `TEST_DETERMINISTIC = 0` enforces external TRNG/DRBG entropy (`rng_valid/data/ready/fault`), isolates public outputs (`pk/sig` on `pub_out`) from secret key output (`sk` on `sec_out`), performs constant-time 64-byte $\tilde{c}$ comparison, strict FIPS 204 `HintBitUnpack` validation, and automatic **8,192-cycle parallel dual-port BRAM + Keccak zeroization** after every operation or on fault/abort. `rtl/mldsa87_axi_wrapper.v` exposes standard **AXI4-Lite** CSR/IRQ control (`VERSION=0x02040087`) and separated **AXI4-Stream** public/secret buses (`s_axis_in`, `m_axis_pub`, `m_axis_sec`).

### Hardware Architecture

```mermaid
flowchart TB
    subgraph WRAP["mldsa87_secure_wrapper (TEST_DETERMINISTIC = 0)"]
        RNG["External TRNG / DRBG<br/>(rng_valid / data / ready / fault)"] --> CORE
        HOST["Host Input Stream<br/>(sk / pk / sig / ctx / msg)"] --> CORE

        subgraph CORE["mldsa87_unified_core (KeyGen · Sign w/ Rejection Loop · Verify · Zeroize)"]
            FSM["Unified Control FSM<br/>(Pure + Internal FIPS 204)"]
            PMEM["poly_mem<br/>16384 × 24-bit TDP BRAM<br/>(64 slots · 12 BRAM36)"]
            BMEM["byte_mem<br/>16384 × 8-bit TDP BRAM<br/>(16 KB · 4 BRAM36)"]
            KEC["keccak_sponge<br/>(64-bit Lane SHAKE128/256<br/>+ 1-cyc Abort Zeroize)"]
            NTT["mldsa_ntt_core<br/>(2-DSP 4-Stage Solinas<br/>NTT / INTT / PW_MAC / AddSub)"]
            AUX["mldsa_aux<br/>(0-DSP Power2Round / Decompose<br/>MakeHint / UseHint / Norm)"]
            SAMP["mldsa_sampler<br/>(ExpandA / ExpandS /<br/>ExpandMask / SampleInBall)"]
            CODEC["mldsa_codec<br/>(11-Mode Bit Pack/Unpack<br/>+ Strict HintBitUnpack)"]
            FSM --- PMEM & BMEM & KEC & NTT & AUX & SAMP & CODEC
            KEC --> SAMP --> PMEM
            PMEM <--> NTT & AUX & CODEC
            CODEC <--> BMEM
        end

        CORE -- "pub_out (pk / sig)" --> PUB["Public I/O Bus"]
        CORE == "sec_out (sk only)" ==> SEC["Isolated Secret Key Channel"]
        Z["zeroize_req / rng_fault"] -. "8,192-cyc Parallel BRAM + Keccak Wipe" .-> CORE
    end
```

### Verified Basys 3 Post-Route PPA (AMD Vivado 2025.2 — `mldsa87_secure_wrapper`)

Full out-of-context synthesis, placement, physical optimization, and routing on **Digilent Basys 3 (`xc7a35tcpg236-1`) @ 100 MHz** (`10.0 ns` period, `TEST_DETERMINISTIC = 0`). Full Vivado reports are stored in [`reports/basys3_100mhz/`](./reports/basys3_100mhz).

| Metric | Used | Available (Basys 3) | Utilization |
|---|---:|---:|---:|
| **Slice LUTs** | **11,597** | 20,800 | **55.75%** |
| **Slice Flip-Flops** | **3,412** | 41,600 | **8.20%** |
| **Latches** | **0** | 41,600 | **0.00%** |
| **Block RAM Tiles** | **16.5** (`16 RAMB36` + `1 RAMB18`) | 50 | **33.00%** |
| **DSP48E1 Slices** | **2** | 90 | **2.22%** |
| **Post-Route Setup WNS / TNS** | **+0.106 ns** / `0.000 ns` | 9,045 endpoints | **100 MHz Closed (0 failing)** |
| **Post-Route Hold WHS / THS** | **+0.132 ns** / `0.000 ns` | 9,045 endpoints | **PASS (0 failing)** |
| **Estimated Fmax** | **~101.1 MHz** | — | Post-Route slow corner |
| **Total On-Chip Power** | **0.290 W** | — | 0.220 W dynamic / 0.070 W static |

### Full-System Basys 3 Live USB-UART Bitstream (`mldsa87_basys3_top` @ 100 MHz)

`rtl/fpga/mldsa87_basys3_top.v` wraps `mldsa87_secure_wrapper` (`TEST_DETERMINISTIC = 0`, routing entropy bytes strictly to `rng_*`) with a 115,200-baud (`8N1`) streaming UART controller (`0xA5` framed commands: `0x01 PING`, `0x10 KEYGEN`, `0x11 SIGN`, `0x12 VERIFY`, `0x30 ZEROIZE`), `btnC` reset, `btnU` **Hardware Panic Zeroize**, and 16 status LEDs (`led[4]` = Verify VALID, `led[5]` = Verify INVALID / tamper alert).

- **Post-Route Utilization & Bitstream (`reports/basys3_uart_100mhz/`):** **11,839 / 20,800 LUTs (56.92%)**, **3,613 FFs (0 latches)**, **16.5 BRAM**, **2 DSP48E1**, **21 bonded IOBs**, **100.0 MHz closed** (`WNS +0.418 ns`, `WHS +0.050 ns`, Est. Fmax `~104.4 MHz`, `0 / 11,155` failing endpoints, `0.322 W`), **0 DRC errors / 0 warnings** on `write_bitstream` (SPIx4 compressed `mldsa87_basys3.bit`).

```bash
# Build Basys 3 100 MHz compressed bitstream (outputs build/basys3_uart_top/mldsa87_basys3.bit)
vivado -mode batch -source scripts/build_basys3_bitstream.tcl -tclargs bitstream

# Run live PC <-> Basys 3 ML-DSA-87 demo over USB-UART
pip install pyserial
python scripts/demo_uart_client.py --port COM4 --mode demo
```

### Measured Latency (XSim Cycle-Accurate @ 100 MHz, Including Auto-Zeroize)

| Operation | Measured Cycles | Latency @ 100 MHz | Notes |
|---|---:|---:|---|
| `mldsa_ntt_core` — Forward NTT | 2,113 | 21.1 µs | 8 stages × 128 butterflies (2 cyc/bf) |
| `mldsa_ntt_core` — Inverse NTT | 2,633 | 26.3 µs | Includes $256^{-1} \bmod q$ scaling |
| `mldsa_ntt_core` — Pointwise MAC | 777 | 7.8 µs | 3-beat conflict-free TDP BRAM MAC |
| **KeyGen** (`pk=2592 B`, `sk=4896 B`) | **210,585** | **2.11 ms** | Includes streaming I/O + 8,192-cyc zeroize |
| **Sign** (1 iteration, `sig=4627 B`) | **371,454** | **3.71 ms** | Unpack/NTT cached once + 1 iter + zeroize |
| **Sign** (per extra rejection iter) | **~171k** | **~1.71 ms** | Hardware rejection loop ($\kappa \mathrel{+}= 7$) |
| **Verify** (`verify_ok` + tamper check) | **226,462** | **2.26 ms** | Constant-time 64 B $\tilde{c}$ compare + zeroize |
| **Parallel Zeroize** (abort / post-op) | **8,192** | **81.9 µs** | Dual-port simultaneous `poly_mem` + `byte_mem` wipe |

### Verification Suite (10/10 RTL Testbenches + ACVP FIPS 204 + Live OpenSSL 3.5+ + C Exhaustive)

| Suite | Scope | Status |
|---|---|---|
| `tests/exhaustive_arith.c` (`gcc -O3 -Werror`) | All **8,380,417** residues of `Power2Round` & 0-DSP `Decompose` + **61.9M+** 4-stage Solinas mul & bit-width bound proofs | **PASS** |
| `tests/test_acvp_mldsa87.py` | FIPS 204 / ACVP conformance: edge/random seeds, 0–255 B context, strict `HintBitUnpack` & exact `||z||_inf` boundary checks | **PASS** |
| `tests/test_openssl_oracle.py` | Pure Python FIPS 204 model vs. live **OpenSSL 3.5+** (KeyGen `pk/sk`, Pure+ctx & Internal det/hedged Sign, Verify, tamper reject) | **PASS** |
| `tb/tb_mod_arith.sv` | 2,100 back-to-back Solinas mul + `mod_add` / `mod_sub` | **PASS** |
| `tb/tb_keccak.sv` | `SHAKE128` (200B→256B), `SHAKE256` (180B→256B) & infinite XOF `abort` | **PASS** |
| `tb/tb_ntt.sv` | All 8 modes (`NTT`, `INTT`, `PW_MUL`, `PW_MAC`, `ADD`, `SUB`, `SHIFT_D`, `NEG`) | **PASS** |
| `tb/tb_aux.sv` | `Power2Round`, `Decompose`, `MakeHint`, `UseHint`, `NormCheck` | **PASS** |
| `tb/tb_sampler.sv` | `RejNTTPoly`, `RejBoundedPoly(η=2)`, `ExpandMask`, `SampleInBall` | **PASS** |
| `tb/tb_codec.sv` | All 11 pack/unpack modes + strict FIPS 204 `HintBitUnpack` rejection | **PASS** |
| `tb/tb_unified.sv` | End-to-end KeyGen, Pure+ctx Sign (multi-iter rejection), Internal Sign, Verify & tamper checks vs. OpenSSL 3.5+ | **PASS** |
| `tb/tb_secure_wrapper.sv` | Production wrapper (`TEST_DETERMINISTIC=0`): TRNG KeyGen, Hedged/Det Sign, pub/sec isolation, `rng_fault` → parallel zeroize → recovery | **PASS** |
| `tb/tb_mldsa87_uart.sv` | Full Basys 3 USB-UART bridge (`TEST_DETERMINISTIC=0` `rng_*`, `PING`, `KEYGEN`, Hedged & Det `SIGN`, `VERIFY` valid+tamper, `ZEROIZE`, `btnU` panic zeroize) | **PASS** |
| `formal/mldsa87_wrapper.sby` | SymbiYosys `mode prove` (Z3 k-induction): strict `pub/sec` channel isolation, fault lockout + zeroize-only recovery, `rng_fault` abort & AXI4-Lite non-interference | **PROVED** |
| `tb/tb_mldsa87_axi.sv` | AXI4-Lite CSR/IRQ + AXI4-Stream (`s_axis_in`, `m_axis_pub`, `m_axis_sec`) backpressure stalls, KeyGen, Hedged Sign, Verify valid+tamper, `ZEROIZE_REQ` | **PASS** |

### Quick Start & Reproduction

```bash
cd ML_DSA_87

# 1. Full regression (C exhaustive + OpenSSL 3.5+ oracle + all 10 RTL benches on XSim or Icarus Verilog)
python3 scripts/run_checks.py --require-oracle --require-rtl

# 2. Run a single RTL testbench
python3 scripts/run_checks.py --rtl-only --bench tb_unified

# 3. Reproduce Basys 3 (xc7a35tcpg236-1) 100 MHz Post-Route synthesis & timing closure (AMD Vivado)
vivado -mode batch -source scripts/synth_mldsa87.tcl -tclargs xc7a35tcpg236-1 10.0
```

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

**ML-DSA-87** (eski adıyla CRYSTALS-Dilithium, NIST Güvenlik Seviyesi 5), [`PolyCrypto` (ML-KEM-1024)](../PolyCrypto) ve [`AES-256-GCM`](../AES-256-GCM) çekirdeklerinin yanına eklenerek **NSA CNSA 2.0** donanım üçlüsünü tamamlar.

Bu proje, **Digilent Basys 3 (`xc7a35tcpg236-1`) FPGA üzerinde 100 MHz** saat frekansında çalışan eksiksiz bir **NIST FIPS 204 `ML-DSA-87`** dijital imza donanım çekirdeğini (`KeyGen`, tam donanım rejection döngülü `Sign`, `Verify` ve paralel `Zeroize`) içerir. Tasarım, canlı **OpenSSL 3.5.4**, saf Python FIPS 204 altın referans modeli, C dilinde kapsamlı 23-bit aritmetik kanıtları ve **10/10 Vivado XSim + Icarus Verilog RTL testbench** paketi ile bayt-birebir doğrulanmıştır.

### Mimari Öne Çıkanlar

- **Ultra-Kompakt 2-DSP Pipeline Solinas Çarpıcı ($q = 2^{23} - 2^{13} + 1$):** $2^{23} \equiv 2^{13} - 1 \pmod q$ özdeşliğini kullanan 4 aşamalı kanonik boru hattı; yalnızca **2 adet DSP48E1** harcar, Montgomery dönüşümü gerektirmez ve doğrudan $[0, q-1]$ kanonik çıktı üretir.
- **0-DSP, Bölmesiz `Decompose` ve `Power2Round`:** $2\gamma_2 = 523{,}776 = 2^{19} - 2^9$ yapısı sayesinde tamamen shift-add ile çalışan `Decompose`, C dilinde tüm **8.380.417 / 8.380.417** kalanda birebir kanıtlanmıştır.
- **Birleşik Senkron TDP BRAM Mimarisi:** UG901 `WRITE_FIRST` uyumlu `poly_mem` (`16384 × 24-bit`, 64 polinom yuvası, 12 BRAM36) + `byte_mem` (`16384 × 8-bit`, 16 KB, 4 BRAM36). $\hat{A}$ (`8×7`) matrisi depolanmadan anlık akışla üretilir; $\hat{s}_1, \hat{s}_2, \hat{t}_0$ imzalama rejection döngüleri boyunca NTT domeninde önbellekte tutulur.
- **64-bit Lane Tamponlu `keccak_sponge`:** 1600-bit dinamik byte mux'larını ortadan kaldırır; `SHAKE128/256` ve tek çevrimlik senkron `abort` sıfırlamalı sonsuz XOF akışını destekler.
- **Pure + Internal FIPS 204 Desteği:** Hem **Pure ML-DSA** (`0x00 || len(ctx) || ctx || M` — OpenSSL 3.5+ varsayılanı, 0–255 B `context-string` destekli) hem **Internal ML-DSA** (`message-encoding:0`, FIPS 204 ACVP uyumlu) ile **Hedged** (TRNG) ve **Deterministik** imzalama desteklenir.
- **Üretim Güvenlik Sarmalayıcısı (`mldsa87_secure_wrapper`) ve SoC AXI Sarmalayıcısı (`mldsa87_axi_wrapper`):** Varsayılan `TEST_DETERMINISTIC = 0` modu harici TRNG/DRBG entropisini (`rng_valid/data/ready/fault`) zorunlu kılar; açık çıktıları (`pk/sig` → `pub_out`) gizli anahtar kanalından (`sk` → `sec_out`) ayırır; sabit zamanlı 64 B $\tilde{c}$ karşılaştırması, katı `HintBitUnpack` doğrulaması ve her işlem/hata/iptal sonrası **8.192 çevrimlik paralel çift-port BRAM + Keccak sıfırlaması** uygular. `rtl/mldsa87_axi_wrapper.v` standart **AXI4-Lite** kontrol/IRQ (`VERSION=0x02040087`) ve ayrılmış **AXI4-Stream** açık/gizli veri yolları sunar.

### Donanım Mimarisi

```mermaid
flowchart TB
    subgraph WRAP["mldsa87_secure_wrapper (TEST_DETERMINISTIC = 0)"]
        RNG["Harici TRNG / DRBG<br/>(rng_valid / data / ready / fault)"] --> CORE
        HOST["Ana Veri Giriş Akışı<br/>(sk / pk / sig / ctx / msg)"] --> CORE

        subgraph CORE["mldsa87_unified_core (KeyGen · Rejection Döngülü Sign · Verify · Zeroize)"]
            FSM["Birleşik Kontrol FSM<br/>(Pure + Internal FIPS 204)"]
            PMEM["poly_mem<br/>16384 × 24-bit TDP BRAM<br/>(64 yuva · 12 BRAM36)"]
            BMEM["byte_mem<br/>16384 × 8-bit TDP BRAM<br/>(16 KB · 4 BRAM36)"]
            KEC["keccak_sponge<br/>(64-bit Lane SHAKE128/256<br/>+ 1-çevrim Abort Sıfırlama)"]
            NTT["mldsa_ntt_core<br/>(2-DSP 4-Aşamalı Solinas<br/>NTT / INTT / PW_MAC / AddSub)"]
            AUX["mldsa_aux<br/>(0-DSP Power2Round / Decompose<br/>MakeHint / UseHint / Norm)"]
            SAMP["mldsa_sampler<br/>(ExpandA / ExpandS /<br/>ExpandMask / SampleInBall)"]
            CODEC["mldsa_codec<br/>(11 Mod Bit Paketleme<br/>+ Katı HintBitUnpack)"]
            FSM --- PMEM & BMEM & KEC & NTT & AUX & SAMP & CODEC
            KEC --> SAMP --> PMEM
            PMEM <--> NTT & AUX & CODEC
            CODEC <--> BMEM
        end

        CORE -- "pub_out (pk / sig)" --> PUB["Açık I/O Veri Yolu"]
        CORE == "sec_out (yalnızca sk)" ==> SEC["İzole Gizli Anahtar Kanalı"]
        Z["zeroize_req / rng_fault"] -. "8.192 Çevrim Paralel BRAM + Keccak Silme" .-> CORE
    end
```

### Doğrulanmış Basys 3 Post-Route PPA (AMD Vivado 2025.2 — `mldsa87_secure_wrapper`)

**Digilent Basys 3 (`xc7a35tcpg236-1`) @ 100 MHz** (`10.0 ns` periyot, `TEST_DETERMINISTIC = 0`) tam sentez, yerleşim, fiziksel optimizasyon ve yönlendirme sonuçları ([`reports/basys3_100mhz/`](./reports/basys3_100mhz)):

| Metrik | Kullanılan | Toplam (Basys 3) | Kullanım Oranı |
|---|---:|---:|---:|
| **Slice LUT** | **11.597** | 20.800 | **%55,75** |
| **Slice Flip-Flop** | **3.412** | 41.600 | **%8,20** |
| **Latch** | **0** | 41.600 | **%0,00** |
| **Block RAM** | **16,5** (`16 RAMB36` + `1 RAMB18`) | 50 | **%33,00** |
| **DSP48E1** | **2** | 90 | **%2,22** |
| **Post-Route Setup WNS / TNS** | **+0,106 ns** / `0,000 ns` | 9.045 uç nokta | **100 MHz Kapalı (0 ihlal)** |
| **Post-Route Hold WHS / THS** | **+0,132 ns** / `0,000 ns` | 9.045 uç nokta | **PASS (0 ihlal)** |
| **Tahmini Fmax** | **~101,1 MHz** | — | Post-Route yavaş köşe |
| **Toplam Çip İçi Güç** | **0,290 W** | — | 0,220 W dinamik / 0,070 W statik |

### Tam Sistem Basys 3 Canlı USB-UART Bitstream (`mldsa87_basys3_top` @ 100 MHz)

`rtl/fpga/mldsa87_basys3_top.v`, üretim modundaki çekirdeği (`TEST_DETERMINISTIC = 0`, entropi baytları doğrudan `rng_*` portuna yönlendirilir) 115.200 baud (`8N1`) akışlı UART kontrolcüsü (`0xA5` çerçeveli `0x01 PING`, `0x10 KEYGEN`, `0x11 SIGN`, `0x12 VERIFY`, `0x30 ZEROIZE`), `btnC` reset, `btnU` **Donanım Panik Zeroize** ve 16 durum LED'i (`led[4]` = Verify GEÇERLİ, `led[5]` = Verify GEÇERSİZ / tamper alarmı) ile sarar.

- **Post-Route Kaynak ve Bitstream (`reports/basys3_uart_100mhz/`):** **11.839 / 20.800 LUT (%56,92)**, **3.613 FF (0 latch)**, **16,5 BRAM**, **2 DSP48E1**, **21 IOB**, **100,0 MHz kapalı** (`WNS +0,418 ns`, `WHS +0,050 ns`, Tahmini Fmax `~104,4 MHz`, `0 / 11.155` ihlal, `0,322 W`), `write_bitstream` üzerinde **0 DRC hatası / 0 uyarı** (SPIx4 sıkıştırılmış `mldsa87_basys3.bit`).

```bash
# Basys 3 100 MHz sıkıştırılmış bitstream üretimi (build/basys3_uart_top/mldsa87_basys3.bit)
vivado -mode batch -source scripts/build_basys3_bitstream.tcl -tclargs bitstream

# USB-UART üzerinden canlı PC <-> Basys 3 ML-DSA-87 demosu
pip install pyserial
python scripts/demo_uart_client.py --port COM4 --mode demo
```

### Ölçülen İşlem Gecikmeleri (XSim @ 100 MHz, Otomatik Zeroize Dahil)

| İşlem | Ölçülen Çevrim | Gecikme (@ 100 MHz) | Açıklama |
|---|---:|---:|---|
| `mldsa_ntt_core` — İleri NTT | 2.113 | 21,1 µs | 8 aşama × 128 kelebek (2 cyc/bf) |
| `mldsa_ntt_core` — Ters NTT | 2.633 | 26,3 µs | $256^{-1} \bmod q$ ölçekleme dahil |
| `mldsa_ntt_core` — Noktasal MAC | 777 | 7,8 µs | 3 vuruşlu çakışmasız TDP BRAM MAC |
| **KeyGen** (`pk=2592 B`, `sk=4896 B`) | **210.585** | **2,11 ms** | Akış I/O + 8.192 çevrim zeroize dahil |
| **Sign** (1 iterasyon, `sig=4627 B`) | **371.454** | **3,71 ms** | Tek seferlik unpack/NTT + 1 iter + zeroize |
| **Sign** (ek rejection iterasyonu başına) | **~171 bin** | **~1,71 ms** | Donanım rejection döngüsü ($\kappa \mathrel{+}= 7$) |
| **Verify** (`verify_ok` + tamper reddi) | **226.462** | **2,26 ms** | Sabit zamanlı 64 B $\tilde{c}$ karşılaştırma + zeroize |
| **Paralel Zeroize** (abort / işlem sonu) | **8.192** | **81,9 µs** | Çift-port eşzamanlı `poly_mem` + `byte_mem` silme |

### Doğrulama Paketi (10/10 RTL Testbench + ACVP FIPS 204 + Canlı OpenSSL 3.5+ + C Kapsamlı)

| Paket | Kapsam | Durum |
|---|---|---|
| `tests/exhaustive_arith.c` (`gcc -O3 -Werror`) | `Power2Round` & 0-DSP `Decompose` için tüm **8.380.417** kalan + **61,9M+** 4 aşamalı Solinas çarpma ve bit-genişliği kanıtları | **PASS** |
| `tests/test_acvp_mldsa87.py` | FIPS 204 / ACVP uygunluğu: uç/rastgele tohumlar, 0–255 B context, katı `HintBitUnpack` ve tam `||z||_inf` sınır testleri | **PASS** |
| `tests/test_openssl_oracle.py` | Saf Python FIPS 204 modeli vs. canlı **OpenSSL 3.5+** (KeyGen `pk/sk`, Pure+ctx & Internal det/hedged Sign, Verify, tamper reddi) | **PASS** |
| `tb/tb_mod_arith.sv` | 2.100 arka arkaya Solinas çarpma + `mod_add` / `mod_sub` | **PASS** |
| `tb/tb_keccak.sv` | `SHAKE128` (200B→256B), `SHAKE256` (180B→256B) & sonsuz XOF `abort` | **PASS** |
| `tb/tb_ntt.sv` | Tüm 8 mod (`NTT`, `INTT`, `PW_MUL`, `PW_MAC`, `ADD`, `SUB`, `SHIFT_D`, `NEG`) | **PASS** |
| `tb/tb_aux.sv` | `Power2Round`, `Decompose`, `MakeHint`, `UseHint`, `NormCheck` | **PASS** |
| `tb/tb_sampler.sv` | `RejNTTPoly`, `RejBoundedPoly(η=2)`, `ExpandMask`, `SampleInBall` | **PASS** |
| `tb/tb_codec.sv` | Tüm 11 pack/unpack modu + katı FIPS 204 `HintBitUnpack` reddi | **PASS** |
| `tb/tb_unified.sv` | Uçtan uca KeyGen, Pure+ctx Sign (çoklu rejection), Internal Sign, Verify & tamper testleri (OpenSSL 3.5+ byte-exact) | **PASS** |
| `tb/tb_secure_wrapper.sv` | Üretim sarmalayıcısı (`TEST_DETERMINISTIC=0`): TRNG KeyGen, Hedged/Det Sign, pub/sec izolasyonu, `rng_fault` → paralel zeroize → kurtarma | **PASS** |
| `tb/tb_mldsa87_uart.sv` | Tam Basys 3 USB-UART köprüsü (`TEST_DETERMINISTIC=0` `rng_*`, `PING`, `KEYGEN`, Hedged & Det `SIGN`, `VERIFY` geçerli+tamper, `ZEROIZE`, `btnU` panik zeroize) | **PASS** |
| `formal/mldsa87_wrapper.sby` | SymbiYosys `mode prove` (Z3 k-tümevarım): `pub/sec` kanal izolasyonu, hata kilitleme + yalnız zeroize kurtarma, `rng_fault` kesme ve AXI4-Lite sızdırmazlık | **PROVED** |
| `tb/tb_mldsa87_axi.sv` | AXI4-Lite CSR/IRQ + AXI4-Stream (`s_axis_in`, `m_axis_pub`, `m_axis_sec`) geri basınç, KeyGen, Hedged Sign, Verify geçerli+tamper, `ZEROIZE_REQ` | **PASS** |

### Hızlı Başlangıç ve Yeniden Üretim

```bash
cd ML_DSA_87

# 1. Tam doğrulama paketi (C kapsamlı aritmetik + OpenSSL 3.5+ oracle + 10/10 RTL testi)
python3 scripts/run_checks.py --require-oracle --require-rtl

# 2. Tek bir RTL testbench'ini çalıştırma
python3 scripts/run_checks.py --rtl-only --bench tb_unified

# 3. Basys 3 (xc7a35tcpg236-1) 100 MHz Post-Route sentez ve zamanlama kapanışı (AMD Vivado)
vivado -mode batch -source scripts/synth_mldsa87.tcl -tclargs xc7a35tcpg236-1 10.0
```
