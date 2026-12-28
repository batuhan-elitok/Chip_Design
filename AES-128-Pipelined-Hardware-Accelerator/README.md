# AES-128 Pipelined Hardware Accelerator

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

A synthesizable Verilog **AES-128** encryption IP for FPGA/SoC integration. The design implements the NIST FIPS 197 forward cipher with a ten-round, fully unrolled 20-stage datapath, a pipelined key schedule, a 128-bit AXI-Stream-style interface, and a BRAM output FIFO with full backpressure handling. A narrow 32-bit word-stream adapter (`aes_word_stream_top`) is also included for board-level integration.

**Status:** XSim RTL (4/4 configurations) & Vivado 2025.2 OOC Post-Route verified. Both integration tops (`aes_axi_stream_wrapper` and `aes_word_stream_top`) close timing cleanly at **100 MHz** out-of-context on Kintex-7 `xc7k70tfbv676-1`.

### Architecture

```mermaid
flowchart LR
    IN[128-bit plaintext stream] --> ARK[Initial AddRoundKey]
    K[Key input] --> LOCK[Key lock and warmup]
    LOCK --> KS[11 round keys]
    KS --> ARK
    KS --> PIPE[10 AES rounds / 20 stages]
    ARK --> PIPE
    PIPE --> FIFO[32-entry BRAM FIFO + output register]
    FIFO --> OUT[128-bit ciphertext stream]
    FIFO -. credit / drain .-> LOCK
    FIFO -. input ready .-> IN
```

| Property | Design / Verified Measurement |
|---|---|
| Algorithm | AES-128 encryption (FIPS 197), 128-bit key and block |
| Datapath | 9 normal rounds + 1 final round without MixColumns (fully unrolled) |
| Round implementation | Synchronous BRAM S-Box ROM + round output register |
| Core latency | 20 registered stages; 20 cycles from input handshake to FIFO write (XSim verified) |
| Unstalled wrapper latency | 22 rising-edge intervals between input and output handshakes (XSim verified) |
| Initiation interval | 1 cycle with stable key and available output credits (128-block consecutive burst verified in XSim) |
| Output buffering | 32 outstanding block credits shared across pipeline, BRAM FIFO, and output register |
| Key changes | Drain old traffic, lock latest key, wait 22-cycle key-schedule warmup, resume |
| Target / Verified Clock | 100 MHz closed post-route (OOC Fmax ~183.15 MHz wide / ~158.53 MHz word-stream) |
| Peak throughput at 100 MHz | 12.8 Gbit/s (1 block/cycle, stable key, unstalled) |
| Verified FPGA target | Kintex-7 `xc7k70tfbv676-1` (Vivado 2025.2 OOC Place & Route; 52 BRAM tiles) |

> The block primitive performs independent AES-128 block encryption; it does not provide an AEAD mode, authentication, nonce management, or decryption. For compact Artix-7/Basys 3 authenticated encryption, see [AES-256-GCM](../AES-256-GCM).

### Verified Post-Route Results (Vivado 2025.2, `xc7k70tfbv676-1`, OOC @ 100 MHz)

| Top Module | Slice LUTs | Slice FFs | Latches | BRAM Tiles | DSPs | WNS (10 ns) | WHS | Est. OOC Fmax |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `aes_axi_stream_wrapper` | **2,493** (6.08%) | **4,272** (5.21%) | **0** | **52** (38.52%) | **0** | **+4.540 ns** | **+0.048 ns** | ~183.15 MHz |
| `aes_word_stream_top` | **2,615** (6.38%) | **4,759** (5.80%) | **0** | **52** (38.52%) | **0** | **+3.692 ns** | **+0.050 ns** | ~158.53 MHz |

Full summary: [results/xsim_and_ooc_summary.txt](results/xsim_and_ooc_summary.txt).

### Repository Layout

```text
rtl/          Synthesizable Verilog RTL (core, key expand, BRAM S-Box, AXI wrapper, 32-bit adapter)
tb/           Self-checking SystemVerilog testbenches (aes_axi_tb.sv, aes_word_stream_tb.sv)
constraints/  100 MHz clock constraint (timer.xdc)
scripts/      Vivado project creation, OOC build, Python model check, and XSim/Icarus regression runner
docs/         Interface contracts, limitations, and verification audit
results/      Python model output and Vivado 2025.2 XSim/OOC verification summary
```

### Quick Start & Verification

#### Prerequisites
- **Python 3.9+**
- **AMD Vivado 2025.2 / XSim** (`xvlog`, `xelab`, `xsim` via `VIVADO_BIN` or `PATH`) — or **Icarus Verilog 11+**

#### 1. Clone and Run All 4 RTL Configurations

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/AES-128-Pipelined-Hardware-Accelerator
python scripts/check_model.py
python scripts/run_tests.py
```

`run_tests.py` runs `default`, `noise` (`ENABLE_NOISE=1`), `ro_model` (`ENABLE_NOISE=1, USE_RING_OSC=1`), and `word_stream` (`aes_word_stream_tb`), failing on any nonzero exit code, `Fatal:`, `ERROR:`, `FAIL`, or missing `PASS` summary.

#### 2. Vivado Batch OOC Synthesis & Place-and-Route

```bash
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_axi_stream_wrapper route
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_word_stream_top route
```

#### 3. Vivado GUI Project Creation

```tcl
cd {C:/path/to/Hardware-Cryptography/AES-128-Pipelined-Hardware-Accelerator}
source scripts/create_project.tcl
```

### Interface & Security Notes

The wide interface transfers one 128-bit block per `TVALID && TREADY` handshake. Presenting a new external key immediately blocks new inputs until all in-flight blocks drain, then locks the new key and completes the 22-cycle key-schedule warmup. The optional noise experiment (`ENABLE_NOISE=0`, `USE_RING_OSC=0` by default) is not Boolean masking or validated DPA protection. See [docs/architecture.md](docs/architecture.md) and [docs/verification.md](docs/verification.md).

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

FPGA/SoC entegrasyonu için geliştirilmiş, sentezlenebilir Verilog **AES-128** şifreleme hızlandırıcısıdır. NIST FIPS 197 ileri şifreleme algoritmasını 10 turlu tamamen açılmış (fully unrolled) **20 aşamalı pipeline**, pipelined key schedule, 128-bit AXI-Stream benzeri arayüz ve backpressure destekli 32 girdili BRAM çıkış FIFO'su ile uygular. Kart düzeyinde entegrasyon için 32-bit dar veri yolu adaptörü (`aes_word_stream_top`) de içerir.

**Durum:** Vivado 2025.2 XSim (4/4 konfigürasyon) ve OOC Post-Route doğrulaması tamamlandı. Hem `aes_axi_stream_wrapper` hem `aes_word_stream_top` üst modülleri Kintex-7 `xc7k70tfbv676-1` üzerinde **100 MHz** zamanlama kısıtını sıfır ihlalle kapatır.

### Mimari ve Temel Özellikler

```mermaid
flowchart LR
    IN["128-bit Düz Metin Akışı"] --> ARK["İlk AddRoundKey"]
    K["Anahtar Girişi"] --> LOCK["Anahtar Kilidi ve Isınma"]
    LOCK --> KS["11 Tur Anahtarı"]
    KS --> ARK
    KS --> PIPE["10 AES Turu / 20 Aşama Pipeline"]
    ARK --> PIPE
    PIPE --> FIFO["32 Girdili BRAM FIFO + Çıkış Kaydı"]
    FIFO --> OUT["128-bit Şifreli Metin Akışı"]
    FIFO -. "kredi / boşaltma" .-> LOCK
    FIFO -. "giriş hazır" .-> IN
```

- **Algoritma:** NIST FIPS 197 AES-128 şifreleme (128-bit anahtar, 128-bit blok).
- **Veri Yolu:** 9 normal tur + MixColumns'suz son tur; senkron BRAM S-Box ROM + tur çıkış register'ı (**20 cycle çekirdek / 22 cycle wrapper gecikmesi**, XSim doğrulanmış).
- **Throughput:** Kararlı anahtar ve boş FIFO kredisiyle **1 blok/clock** (128 ardışık blok burst XSim'de doğrulandı; 100 MHz'de 12,8 Gbit/s tepe verim).
- **Anahtar Geçişi:** Yeni anahtar geldiğinde mevcut in-flight bloklar boşaltılır, yeni anahtar kilitlenir ve 22-cycle key-schedule ısınması tamamlanınca akış devam eder.
- **Not:** Bu çekirdek ham blok şifreleyici (ECB primitive) olup kimlik doğrulama/GCM sağlamaz; Basys 3 uyumlu AEAD çözümü için bkz. [AES-256-GCM](../AES-256-GCM).

### Doğrulanmış Post-Route Sonuçları (Vivado 2025.2, `xc7k70tfbv676-1`, OOC @ 100 MHz)

| Üst Modül | Slice LUT | Slice FF | Latch | BRAM Tile | DSP | WNS (10 ns) | WHS | Tahmini OOC Fmax |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `aes_axi_stream_wrapper` | **2.493** (%6,08) | **4.272** (%5,21) | **0** | **52** (%38,52) | **0** | **+4,540 ns** | **+0,048 ns** | ~183,15 MHz |
| `aes_word_stream_top` | **2.615** (%6,38) | **4.759** (%5,80) | **0** | **52** (%38,52) | **0** | **+3,692 ns** | **+0,050 ns** | ~158,53 MHz |

Tam özet: [results/xsim_and_ooc_summary.txt](results/xsim_and_ooc_summary.txt).

### Klasör Yapısı

```text
rtl/          Sentezlenebilir Verilog RTL dosyaları
tb/           Otomatik kontrollü SystemVerilog testbench'leri (aes_axi_tb.sv, aes_word_stream_tb.sv)
constraints/  100 MHz saat kısıt dosyası (timer.xdc)
scripts/      Vivado proje kurulumu, OOC sentez, Python model ve XSim/Icarus test betikleri
docs/         Arayüz sözleşmeleri ve doğrulama raporu
results/      Python model çıktısı ve Vivado 2025.2 XSim/OOC özet raporu
```

### Kurulum ve Çalıştırma (Sıfırdan)

#### Gereksinimler
- **Python 3.9+**
- **AMD Vivado 2025.2 / XSim** (`VIVADO_BIN` veya `PATH` üzerinde) — veya **Icarus Verilog 11+**

#### 1. Klonlama ve 4 Konfigürasyon RTL Doğrulaması

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/AES-128-Pipelined-Hardware-Accelerator
python scripts/check_model.py
python scripts/run_tests.py
```

#### 2. Vivado Batch OOC Sentez ve Place & Route

```bash
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_axi_stream_wrapper route
vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_word_stream_top route
```

> **Güvenlik Notu:** Opsiyonel gürültü deneyi varsayılan olarak kapalıdır (`ENABLE_NOISE=0`, `USE_RING_OSC=0`); fiziksel DPA/SCA koruması olarak değerlendirilmemelidir. Ayrıntılar için bkz. [docs/architecture.md](docs/architecture.md) ve [docs/verification.md](docs/verification.md).
