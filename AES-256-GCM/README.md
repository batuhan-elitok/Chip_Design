# AES-256-GCM — Compact Authenticated Encryption Hardware Core (FIPS 197 / SP 800-38D)

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

**AES-256-GCM** is a compact, synthesizable Verilog RTL hardware core implementing NIST **FIPS 197 (AES-256)** and **SP 800-38D (Galois/Counter Mode)** authenticated encryption with associated data (AEAD). Designed to co-reside alongside the **PolyCrypto ML-KEM-1024** post-quantum core on a single **Basys 3 (`xc7a35tcpg236-1`)** FPGA, it uses only **2,476 LUTs (11.90%)** post-route and closes timing cleanly at **100 MHz** (`WNS +1.089 ns`, Fmax ~112.22 MHz).

### Architecture & Key Features

```mermaid
flowchart LR
    EXT["ext_key[255:0]\n(Standalone)"] --> KMUX[Key Mux + Zeroize]
    SEC["sec_key_* 8-bit Stream\n(key_stream_loader ← ML-KEM ss)"] --> KMUX
    KMUX --> AES["aes256_core\n(FIPS 197, 14 Rounds, 15 clk,\nOn-the-Fly Key Schedule)"]
    IV["96-bit IV → J0 & inc32(CTR)"] --> AES
    IN["128-bit AXI-Stream In\n(AAD tuser=1 / Data tuser=0\n+ tkeep[15:0] + tlast)"] --> FSM["aes256_gcm_top FSM\n(CTR XOR, Byte Mask,\nLen(A)||Len(C), Tag Verify)"]
    AES --> FSM
    FSM <--> GHASH["ghash_core\n(SP 800-38D GF(2^128),\nRadix-16, 33 clk/block)"]
    FSM --> OUT["128-bit AXI-Stream Out\n(CT / PT + tkeep + tlast)"]
    FSM --> TAG["tag_out[127:0], tag_valid\nauth_ok / auth_fail (constant-time)"]
```

- **Two-Layer Modular Design (`` `default_nettype none ``, 0 latches):**
  1. `rtl/aes256_core.v` + `rtl/aes256_sbox.v` (**FIPS 197**): Compact iterative encrypt-only AES-256 engine (**14 rounds**, **15 cycles/block**) with **on-the-fly key expansion** (`RK[0..14]`, avoiding a 15×128-bit round-key mux) and automatic post-block state clearing.
  2. `rtl/ghash_core.v` (**SP 800-38D §6.3**): Compact iterative Radix-16 (4 bits/cycle, 33 cycles/block) `GF(2^128)` multiplier ($P(x) = x^{128} + x^7 + x^2 + x + 1$).
  3. `rtl/key_stream_loader.v` + `rtl/aes256_gcm_top.v`: Full AEAD engine supporting 96-bit IV (`J0 = IV || 32'h1`, `ICB = IV || 32'h2`, `inc32`), empty/multi-block/partial-last-block (1..15B via `tkeep[15:0]`) AAD and payload, AXI-Stream backpressure, and **single-cycle constant-time 128-bit Tag verification** (`auth_ok` / `auth_fail`).
- **Dual Key-Provisioning Mode:**
  - **Standalone (`use_sec_key = 0`):** Direct 256-bit `ext_key` input.
  - **ML-KEM-1024 Direct Secret Channel (`use_sec_key = 1`):** Connects directly to `PolyCrypto/rtl/mlkem_secure_wrapper.v`'s `sec_out_*` 8-bit secret port (`sec_key_valid/data/last/ready`), ingesting exactly 32 bytes MSB-first without exposing key material to any external bus, enforcing exact 32-byte length (`key_err` + wipe on short/long frames).
- **Synchronous `zeroize`:** Single-cycle wipe of all key, subkey $H$, $E_K(J_0)$, counter, GHASH accumulator, AES round-key/state, and output tag registers.

### Measured Results (Vivado 2025.2, Basys 3 `xc7a35tcpg236-1` Post-Route @ 100 MHz)

| Metric | Measured Value | Basys 3 Capacity |
|---|---:|---:|
| Slice LUTs | **2,476** | 20,800 (11.90%) |
| Slice Flip-Flops | **3,046** (**0 latches**) | 41,600 (7.32%) |
| Block RAM Tiles | **4.5** (9× `RAMB18E1`) | 50 (9.00%) |
| DSP48E1 | **0** | 90 (0.00%) |
| Timing @ 100 MHz (`10.0 ns`) | **WNS `+1.089 ns`**, **WHS `+0.101 ns`** | Est. Fmax ~**112.22 MHz** |
| Total On-Chip Power | **0.103 W** (0.034 W dynamic) | — |
| Post-Route DRC | **0 Errors** | — |

Full report: [reports/fpga_basys3_aes256_gcm_postroute.txt](reports/fpga_basys3_aes256_gcm_postroute.txt).

### Repository Layout

```text
rtl/       aes256_sbox.v, aes256_core.v, ghash_core.v, key_stream_loader.v, aes256_gcm_top.v
model/     Pure-Python FIPS 197 + SP 800-38D model & live OpenSSL 3.5+ libcrypto EVP oracle
tb/        tb_aes256_core.sv, tb_aes256_gcm.sv + NIST/OpenSSL golden vectors
scripts/   gen_vectors.py, run_checks.py, synth_aes256_gcm.tcl
reports/   Basys 3 post-route utilization, timing, and power summary
```

### Quick Start & Verification

#### Prerequisites
- **Python 3.9+**, **OpenSSL 3.5+** (`libcrypto` for live EVP differential oracle)
- **AMD Vivado 2025.2 / XSim** (for RTL simulation and Basys 3 synthesis)

#### 1. Clone and Run Full Verification (NIST + OpenSSL 3.5.4 + Vivado XSim)

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/AES-256-GCM
python scripts/run_checks.py --require-rtl --require-oracle
```

#### 2. Basys 3 Out-of-Context Synthesis & Place-and-Route

```bash
vivado -mode batch -source scripts/synth_aes256_gcm.tcl -tclargs xc7a35tcpg236-1 10.0
```

> Automated CI verification runs on every push and Pull Request via [`.github/workflows/ci.yml`](../.github/workflows/ci.yml).

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

**AES-256-GCM**, NIST **FIPS 197 (AES-256)** ve **SP 800-38D (Galois/Counter Mode)** kimlik doğrulamalı şifreleme (AEAD) standardının kompakt ve sentezlenebilir Verilog RTL donanım gerçeklemesidir. **PolyCrypto ML-KEM-1024** kuantum-sonrası çekirdeğiyle tek bir **Basys 3 (`xc7a35tcpg236-1`)** FPGA üzerine rahatça sığacak şekilde tasarlanmıştır; Post-Route yalnızca **2.476 LUT (%11,90)** tüketir ve **100 MHz** saat kısıtını (`WNS +1,089 ns`, tahmini Fmax ~112,22 MHz) sıfır ihlalle kapatır.

### Mimari ve Öne Çıkan Özellikler

```mermaid
flowchart LR
    EXT["ext_key[255:0]\n(Bağımsız Mod)"] --> KMUX["Anahtar Seçici + Sıfırlama"]
    SEC["sec_key_* 8-bit Akış\n(key_stream_loader ← ML-KEM ss)"] --> KMUX
    KMUX --> AES["aes256_core\n(FIPS 197, 14 Tur, 15 clk,\nAnlık Tur Anahtarı Üretimi)"]
    IV["96-bit IV → J0 ve inc32(CTR)"] --> AES
    IN["128-bit AXI-Stream Giriş\n(AAD tuser=1 / Veri tuser=0\n+ tkeep[15:0] + tlast)"] --> FSM["aes256_gcm_top FSM\n(CTR XOR, Byte Maske,\nLen(A)||Len(C), Tag Kontrol)"]
    AES --> FSM
    FSM <--> GHASH["ghash_core\n(SP 800-38D GF(2^128),\nRadix-16, 33 clk/blok)"]
    FSM --> OUT["128-bit AXI-Stream Çıkış\n(CT / PT + tkeep + tlast)"]
    FSM --> TAG["tag_out[127:0], tag_valid\nauth_ok / auth_fail (sabit zamanlı)"]
```

- **İki Katmanlı Modüler RTL (`` `default_nettype none ``, 0 latch):**
  1. `rtl/aes256_core.v` + `rtl/aes256_sbox.v` (**FIPS 197**): 256-bit anahtar, 128-bit blok, **14 tur** (15 tur anahtarı `RK[0..14]`), **on-the-fly key schedule**'lı kompakt iteratif (15 clock/blok) encrypt-only çekirdek.
  2. `rtl/ghash_core.v` (**SP 800-38D §6.3**): Radix-16 (4 bit/clock, 33 clock/blok) kompakt `GF(2^128)` GHASH motoru.
  3. `rtl/key_stream_loader.v` + `rtl/aes256_gcm_top.v`: 96-bit IV, boş/çok bloklu/kısmi son bloklu (`tkeep[15:0]`) AAD ve veri akışı, 128-bit AXI-Stream backpressure, decrypt modunda **sabit zamanlı (constant-time) 128-bit Tag doğrulaması** (`auth_ok` / `auth_fail`) ve tüm gizli kayıtları tek çevrimde temizleyen `zeroize`.
- **Çift Kullanım Arayüzü:**
  - **Standalone (`use_sec_key=0`):** Harici 256-bit `ext_key` ile bağımsız kullanım.
  - **ML-KEM-1024 Entegrasyonu (`use_sec_key=1`):** `PolyCrypto/rtl/mlkem_secure_wrapper.v` içindeki `sec_out_*` gizli kanalına doğrudan bağlanarak tam 32 byte (`ss`) anahtarı dış bus'a çıkarmadan içeri alır; kısa/uzun çerçevede `key_err` üretip siler.

### Ölçülen Sonuçlar (Vivado 2025.2, Basys 3 `xc7a35tcpg236-1` Post-Route @ 100 MHz)

| Metrik | Ölçülen Değer | Basys 3 Kapasitesi |
|---|---:|---:|
| Slice LUT | **2.476** | 20.800 (%11,90) |
| Slice Flip-Flop | **3.046** (**0 latch**) | 41.600 (%7,32) |
| Block RAM Tile | **4,5** (9× `RAMB18E1`) | 50 (%9,00) |
| DSP48E1 | **0** | 90 (%0,00) |
| Timing @ 100 MHz (`10,0 ns`) | **WNS `+1,089 ns`**, **WHS `+0,101 ns`** | Fmax ~**112,22 MHz** |
| Toplam Çip İçi Güç | **0,103 W** (0,034 W dinamik) | — |
| XSim Doğrulama | `tb_aes256_core` (68 vektör) + `tb_aes256_gcm` (24 enc/dec + 64 tamper) | **%100 PASS** |

Tam rapor: [reports/fpga_basys3_aes256_gcm_postroute.txt](reports/fpga_basys3_aes256_gcm_postroute.txt).

### Klasör Yapısı

```text
rtl/       aes256_sbox.v, aes256_core.v, ghash_core.v, key_stream_loader.v, aes256_gcm_top.v
model/     Saf Python FIPS 197 + SP 800-38D modeli ve canlı OpenSSL 3.5+ libcrypto EVP oracle
tb/        tb_aes256_core.sv, tb_aes256_gcm.sv + NIST/OpenSSL altın vektörleri
scripts/   gen_vectors.py, run_checks.py, synth_aes256_gcm.tcl
reports/   Basys 3 post-route kaynak, timing ve güç özeti
```

### Kurulum ve Çalıştırma (Sıfırdan)

#### Gereksinimler
- **Python 3.9+**, **OpenSSL 3.5+** (canlı EVP oracle için `libcrypto`)
- **AMD Vivado 2025.2 / XSim**

#### 1. Klonlama ve Tam Doğrulama (NIST + OpenSSL 3.5.4 + Vivado XSim)

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/AES-256-GCM
python scripts/run_checks.py --require-rtl --require-oracle
```

#### 2. Basys 3 OOC Sentez ve Place & Route

```bash
vivado -mode batch -source scripts/synth_aes256_gcm.tcl -tclargs xc7a35tcpg236-1 10.0
```

> Otomatik GitHub Actions CI doğrulaması her push ve Pull Request'te [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) üzerinden çalışır. Uçtan uca `ML-KEM-1024 + AES-256-GCM` hibrit birleşimi için bkz. [PQC_Hybrid_CNSA2](../PQC_Hybrid_CNSA2).
