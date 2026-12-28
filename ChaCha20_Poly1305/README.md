# ChaCha20-Poly1305 — FPGA Authenticated Encryption (AEAD) Core

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

Synthesizable Verilog **ChaCha20-Poly1305** authenticated encryption with associated data (RFC 8439 AEAD) hardware design verified for **Artix-7 Basys 3 (`xc7a35tcpg236-1`)** using **AMD Vivado 2025.2**. Includes RTL cores, UART/board top-level wrappers, Basys 3 constraints, 11 Vivado/XSim testbenches, an independent Python golden model, and reproducible Tcl build scripts.

```mermaid
flowchart LR
    UART["Basys 3 UART Wrapper\n(aead_basys3_top / uart_rx,tx)"] <--> AEAD["chacha20_poly1305_aead\n(RFC 8439 FSM)"]
    AEAD <--> CHACHA["chacha_core\n(256-bit Key + 96-bit Nonce\nKeystream & OTK)"]
    AEAD <--> POLY["poly1305_core\n(130-bit MAC Authenticator\n16x DSP48E1)"]
    AEAD --> OUT["Ciphertext / Plaintext\n+ 128-bit Auth Tag"]
```

### Verified Results (`xc7a35tcpg236-1`, Vivado 2025.2)

| Scope | Top Module | Slice LUTs | Slice FFs | BRAM | DSP48E1 | Clock / Fmax | Timing Closure |
|---|---|---:|---:|---:|---:|---|---|
| **Full System (UART + Basys 3)** | `aead_basys3_top` | **6,646** | **5,295** | **0** | **16** | **75.00 MHz** | WNS `+0.132 ns`, WHS `+0.017 ns` |
| **Core OOC** | `chacha20_poly1305_aead` | **5,422** *(+348 LUTRAM)* | **3,776** | **0** | **16** | **84.50 MHz** *(est. Fmax)* | 4 KB encrypt: 4,246 cycles |

- **Vivado XSim / Icarus Verilog Regression:** `11/11 PASS` (`scripts/run_rtl_tests.py` & `reports/regression_status.txt`, verified in GitHub Actions CI)
- **Independent Python Golden Model:** `6/6 PASS` (`scripts/golden_model.py`)

### Repository Layout

```text
rtl/             Synthesizable Verilog RTL (chacha20/, poly1305/, aead/, fpga/ UART wrappers)
sim/             11 Vivado/XSim testbenches (RFC 8439, AAD, enc/dec, verify, throughput, UART)
constraints/     Basys 3 pin and clock constraints (basys3_aead.xdc)
vivado_project/  Portable Vivado project file (chacha20_poly1305_final.xpr)
scripts/         Project creation, OOC synthesis, regression, and Python golden model scripts
reports/         Measured timing, utilization, and regression reports
PROJE_OZETI.md   Turkish project architecture summary
TEST_KAPSAMI.md  Turkish testbench coverage notes
```

### Quick Start & Verification

#### 1. Run Independent Python Golden Model

```bash
cd ChaCha20_Poly1305
python scripts/golden_model.py
```

Expected output: `GOLDEN_MODEL: 6/6 PASS`.

#### 2. Run All 11 RTL Testbenches (XSim or Icarus Verilog — Command Line)

```bash
cd ChaCha20_Poly1305
python scripts/run_rtl_tests.py
```

Expected output: `ALL CHACHA20-POLY1305 RTL CHECKS PASSED: 11/11`.

Alternatively, open `vivado_project/chacha20_poly1305_final.xpr` in Vivado 2025.2 (default synthesis top: `aead_basys3_top`, default sim top: `tb_aead_verify`) and run in the Vivado Tcl Console:

```tcl
source [file join [file dirname [get_property DIRECTORY [current_project]]] scripts run_all_tests.tcl]
```

Expected output: `REGRESSION_DONE: 11/11 PASS`.

#### 3. Recreate Project & Generate Bitstream (Batch)

```bash
vivado -mode batch -source scripts/create_project.tcl
```

The script uses only relative paths inside this folder. To generate a board bitstream, run **Generate Bitstream** on `aead_basys3_top` inside Vivado.

### Attribution

Original Secworks and Assured AB license headers in third-party source files are preserved.

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

**Artix-7 Basys 3 (`xc7a35tcpg236-1`)** için **AMD Vivado 2025.2** ile doğrulanmış, sentezlenebilir Verilog **ChaCha20-Poly1305** (RFC 8439 AEAD) donanım tasarımıdır. RTL çekirdekleri, UART/kart üst modülleri, Basys 3 kısıt dosyası, 11 Vivado/XSim testbench'i, bağımsız Python referans modeli ve yeniden üretilebilir Tcl betiklerini içerir.

```mermaid
flowchart LR
    UART["Basys 3 UART Sarmalayıcı\n(aead_basys3_top / uart_rx,tx)"] <--> AEAD["chacha20_poly1305_aead\n(RFC 8439 FSM)"]
    AEAD <--> CHACHA["chacha_core\n(256-bit Anahtar + 96-bit Nonce\nAkış Şifresi ve OTK)"]
    AEAD <--> POLY["poly1305_core\n(130-bit MAC Doğrulayıcı\n16x DSP48E1)"]
    AEAD --> OUT["Şifreli / Düz Metin\n+ 128-bit Doğrulama Etiketi"]
```

### Doğrulanmış Sonuçlar (`xc7a35tcpg236-1`, Vivado 2025.2)

| Kapsam | Üst Modül | Slice LUT | Slice FF | BRAM | DSP48E1 | Saat / Fmax | Zamanlama Kapanışı |
|---|---|---:|---:|---:|---:|---|---|
| **Tam Sistem (UART + Basys 3)** | `aead_basys3_top` | **6,646** | **5,295** | **0** | **16** | **75.00 MHz** | WNS `+0.132 ns`, WHS `+0.017 ns` |
| **Core OOC** | `chacha20_poly1305_aead` | **5,422** *(+348 LUTRAM)* | **3,776** | **0** | **16** | **84.50 MHz** *(tahmini Fmax)* | 4 KB şifreleme: 4,246 çevrim |

- **Vivado XSim / Icarus Verilog Regresyonu:** `11/11 PASS` (`scripts/run_rtl_tests.py` ve `reports/regression_status.txt`, GitHub Actions CI'da doğrulanır)
- **Bağımsız Python Referans Modeli:** `6/6 PASS` (`scripts/golden_model.py`)

### Klasör Yapısı

- `rtl/`: sentezlenebilir Verilog kaynakları (`chacha20/`, `poly1305/`, `aead/`, `fpga/`)
- `sim/`: 11 Vivado/XSim testbench dosyası
- `constraints/`: Basys 3 pin ve saat kısıtları (`basys3_aead.xdc`)
- `vivado_project/`: doğrudan açılabilir Vivado proje dosyası (`chacha20_poly1305_final.xpr`)
- `scripts/`: proje oluşturma, OOC sentez, regresyon ve Python referans model betikleri
- `reports/`: ölçülmüş zamanlama, kaynak kullanımı ve regresyon raporları
- `PROJE_OZETI.md` / `TEST_KAPSAMI.md`: mimari özeti ve test kapsamı notları

### Hızlı Başlangıç

1. **Bağımsız Python referans modeli:**
   ```bash
   cd ChaCha20_Poly1305
   python scripts/golden_model.py
   ```
   Beklenen çıktı: `GOLDEN_MODEL: 6/6 PASS`.

2. **11 RTL testbench'inin tamamı (komut satırı — XSim veya Icarus Verilog):**
   ```bash
   cd ChaCha20_Poly1305
   python scripts/run_rtl_tests.py
   ```
   Beklenen çıktı: `ALL CHACHA20-POLY1305 RTL CHECKS PASSED: 11/11`. Alternatif olarak `vivado_project/chacha20_poly1305_final.xpr` dosyasını Vivado 2025.2 ile açıp Tcl Console'da çalıştırın:
   ```tcl
   source [file join [file dirname [get_property DIRECTORY [current_project]]] scripts run_all_tests.tcl]
   ```
   Beklenen çıktı: `REGRESSION_DONE: 11/11 PASS`.

3. **Projeyi sıfırdan oluşturma:**
   ```bash
   vivado -mode batch -source scripts/create_project.tcl
   ```
   Betik yalnızca klasör içi göreli yolları kullanır. Kart bitstream'i üretmek için Vivado'da `aead_basys3_top` üzerinde **Generate Bitstream** çalıştırılabilir.

### Lisans ve Atıf

Kaynak dosyalarındaki Secworks ve Assured AB lisans başlıkları korunmuştur.
