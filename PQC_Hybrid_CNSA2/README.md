# PQC Hybrid CNSA 2.0 — ML-KEM-1024 + AES-256-GCM Hardware System

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

**PQC_Hybrid_CNSA2** integrates our verified **PolyCrypto** NIST FIPS 203 **ML-KEM-1024** post-quantum key encapsulation core with our compact NIST FIPS 197 / SP 800-38D **AES-256-GCM** authenticated encryption core into a single **CNSA 2.0-aligned** FPGA hardware system (`rtl/pqc_cnsa2_hybrid_top.v`). The complete hybrid system fits comfortably on a single **Basys 3 (`xc7a35tcpg236-1`)** FPGA at **64.02% LUT utilization (13,316 / 20,800 LUTs)**, **0 latches**, **0 DRC errors**, and closes post-route timing cleanly at a unified **100.0 MHz** clock (`WNS = +0.266 ns`, Est. Fmax `~102.7 MHz`) in **AMD Vivado 2025.2**.

### Architecture & Hardware Secret Isolation

```mermaid
flowchart LR
    EXT_IN["Public/Cmd In (ek / dk||ct)\n+ Production RNG (d||z, m)"] --> KEM["PolyCrypto\nmlkem_secure_wrapper\n(ML-KEM-1024, 100 MHz)"]
    KEM -- "pub_out_* (ek / ct)" --> PUB["External Public Port"]
    KEM -- "sec_out_* (op=0: dk 3168B)" --> DK["External dk Port\n(gated 0 on Encaps/Decaps)"]
    KEM -. "sec_out_* (op=1,2: ss 32B)\nSTRICTLY INTERNAL — NO EXT PINS" .-> GCM["AES-256-GCM\naes256_gcm_top\n(key_stream_loader)"]
    AXIS_IN["128-bit AXI-Stream\n(AAD / PT / CT)"] --> GCM
    GCM --> AXIS_OUT["128-bit AXI-Stream\n(CT / PT + Tag + auth_ok/fail)"]
    Z["sys_zeroize"] -. "Wipe Key/GHASH/AES + Scrub KEM" .-> KEM
    Z -.-> GCM
```

- **Zero External Leakage of Shared Secret (`ss`):**
  - During **KeyGen (`op=0`)**, `sec_out_*` routes `dk` (3,168 B) to `dk_out_*` while the AES-256-GCM key loader remains disabled (`gcm_key_loaded = 0`).
  - During **Encaps (`op=1`)** and **Decaps (`op=2`)**, `sec_out_*` routes the 32-byte (256-bit) shared secret `ss` **strictly internally** into `aes256_gcm_top`'s `key_stream_loader`; `dk_out_valid` and `dk_out_data` are hard-gated to `0`.
  - Any KEM `abort` or `error` (`timeout_fault` / `entropy_fault`) immediately wipes partial key bytes in `key_stream_loader`.
  - **`sys_zeroize`** simultaneously clears all AES-256-GCM key/subkey/GHASH/AES/Tag registers and triggers `mlkem_secure_wrapper` abort + parallel BRAM/leaf scrub if active.

### Measured Basys 3 Post-Route Results (Vivado 2025.2, `xc7a35tcpg236-1` @ 100 MHz)

| Module / Metric | Slice LUTs | Slice FFs | Latches | BRAM Tiles | DSP48E1 |
|---|---:|---:|---:|---:|---:|
| `u_mlkem` (`PolyCrypto` ML-KEM-1024) | 10,981 | 2,506 | 0 | 5.0 | 9 |
| `u_aes_gcm` (`AES-256-GCM`) | 2,335 | 3,046 | 0 | 4.5 | 0 |
| `pqc_cnsa2_hybrid_top` glue | 0 | 3 | 0 | — | 0 |
| **Total Hybrid System** | **13,316 / 20,800 (64.02%)** | **5,555 / 41,600 (13.35%)** | **0** | **9.5 / 50 (19.00%)** | **9 / 90 (10.00%)** |

- **Timing (`10.000 ns` / 100.0 MHz):** `WNS = +0.266 ns`, `WHS = +0.098 ns`, `TNS = 0.000 ns` (0 failing / 15,178 endpoints; Est. Fmax `~102.7 MHz` — single unified 100 MHz clock domain with zero CDC).
- **Power & DRC:** **0.258 W** total on-chip power (`0.189 W` dynamic), **0 DRC errors**.
- **Full-System Basys 3 Board + USB-UART Bitstream (`pqc_hybrid_basys3_top`):** **14,220 / 20,800 LUTs (68.37%)**, **6,563 FFs (0 latches)**, **9.5 BRAM**, **9 DSP**, **100.0 MHz closed** (`WNS +0.087 ns`, `WHS +0.028 ns`, 0 failing / 21,086 endpoints, `0.295 W`), **0 DRC errors / 0 warnings** on `write_bitstream`.
- Full reports: [reports/fpga_basys3_hybrid_cnsa2_postroute.txt](reports/fpga_basys3_hybrid_cnsa2_postroute.txt) · [reports/fpga_basys3_uart_fullsystem_postroute.txt](reports/fpga_basys3_uart_fullsystem_postroute.txt).

### Basys 3 Live USB-UART Demo (`115200 8N1`)

`rtl/fpga/pqc_hybrid_basys3_top.v` wraps the hybrid system with a 64-byte RX-FIFO streaming UART controller (`0xA5` framed commands: `0x01 PING`, `0x10 KEM_KEYGEN`, `0x11 KEM_ENCAPS`, `0x12 KEM_DECAPS`, `0x20 GCM_ENCRYPT`, `0x21 GCM_DECRYPT`, `0x30 SYS_ZEROIZE`). Shared secret `ss` **never touches UART TX**.

- **Board Controls:** `btnC` (`U18`) = Reset · `btnU` (`T18`) = **Hardware Panic Zeroize** (wipes keys & BRAMs immediately).
- **Status LEDs:** `led[0]` Heartbeat · `led[1]` KEM ready · `led[2]` KEM busy · `led[3]` Internal GCM key loaded (`ss`) · `led[4]` GCM busy · `led[5]` `AUTH_OK` · `led[6]` `AUTH_FAIL` (tamper alert) · `led[7]` Fault.

```bash
# Build Basys 3 100 MHz compressed bitstream (outputs build/basys3_uart_top/pqc_hybrid_basys3.bit)
vivado -mode batch -source scripts/build_basys3_bitstream.tcl -tclargs bitstream

# Run live PC <-> Basys 3 CNSA 2.0 demo (or --mode chat)
pip install pyserial
python scripts/demo_uart_client.py --port COM4 --mode demo
```

### End-to-End XSim Verification (`tb/tb_pqc_cnsa2_hybrid.sv`)

Verified against live **OpenSSL 3.5.4** (`ML-KEM-1024` + `AES-256-GCM`) golden vectors in Vivado 2025.2 XSim:

1. **Party A KeyGen:** `ek=1568 B`, `dk=3168 B`, `gcm_key_loaded=0` (`140,012` cycles / ~1.40 ms @ 100 MHz).
2. **Party B Encaps(`ek`):** `ss_B` flows strictly internally to AES-256-GCM (`dk_out_valid` never asserts), `ct=1568 B` (`167,445` cycles / ~1.67 ms @ 100 MHz).
3. **Party B AES-256-GCM Encrypt:** 22 B AAD + 53 B plaintext → ciphertext & 128-bit Tag match OpenSSL 3.5.4 bit-for-bit.
4. **Session `sys_zeroize`:** Wipes `key_reg`, `key_stream_loader.key_out`, `H`, GHASH & Tag registers.
5. **Party A Decaps(`dk`, `ct`):** `ss_A` flows strictly internally to AES-256-GCM, zero external outputs (`228,824` cycles / ~2.29 ms @ 100 MHz).
6. **Party A AES-256-GCM Decrypt (Valid):** Plaintext recovered 100%, `auth_ok=1, auth_fail=0`.
7. **All 4 Tamper Rejections:** 1-bit flip in GCM Ciphertext, Tag, AAD, and ML-KEM `ct` (constant-time `228,824`-cycle implicit rejection `ss_bad` → GCM `auth_fail=1`) all rejected!

### Repository Layout

```text
rtl/          pqc_cnsa2_hybrid_top.v + rtl/fpga/ (Basys 3 UART top, RX/TX PHY, LEDs, Panic Zeroize)
constraints/  basys3_pqc_hybrid.xdc (Digilent Basys 3 100 MHz clock, UART, buttons, LEDs, SPIx4)
tb/           tb_pqc_cnsa2_hybrid.sv, tb_pqc_hybrid_uart.sv + OpenSSL 3.5.4 golden vector
scripts/      gen_hybrid_vectors.py, run_checks.py, synth_hybrid_basys3.tcl, build_basys3_bitstream.tcl, demo_uart_client.py
reports/      Basys 3 OOC & full-system UART bitstream post-route summaries
```

### Quick Start & Verification

#### Prerequisites
- **Python 3.9+**, **OpenSSL 3.5+**
- **AMD Vivado 2025.2 / XSim**

#### 1. Clone and Run End-to-End XSim Verification

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/PQC_Hybrid_CNSA2
python scripts/run_checks.py --require-rtl
```

#### 2. Basys 3 Out-of-Context Synthesis & Place-and-Route

```bash
vivado -mode batch -source scripts/synth_hybrid_basys3.tcl -tclargs xc7a35tcpg236-1 10.0
```

> Automated end-to-end CI verification runs on every push and Pull Request via [`.github/workflows/ci.yml`](../.github/workflows/ci.yml).

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

**PQC_Hybrid_CNSA2**, doğrulanmış **PolyCrypto** (`ML-KEM-1024`) kuantum-sonrası anahtar kapsülleme çekirdeği ile kompakt **AES-256-GCM** kimlik doğrulamalı şifreleme çekirdeğini tek bir **CNSA 2.0** donanım sisteminde (`rtl/pqc_cnsa2_hybrid_top.v`) birleştirir. Birleşik sistem tek bir **Basys 3 (`xc7a35tcpg236-1`)** FPGA üzerine **13.316 / 20.800 LUT (%64,02)**, **5.555 FF (0 latch)**, **9,5 BRAM** ve **9 DSP** ile rahatça sığar ve **AMD Vivado 2025.2** Post-Route doğrulamasında tek ortak **100,0 MHz** saat domain'inde (`WNS = +0,266 ns`, ~102,7 MHz Fmax) sıfır ihlalle kapanır.

### Mimari ve Donanım Gizlilik İzolasyonu

```mermaid
flowchart LR
    EXT_IN["Açık/Komut Girişi (ek / dk||ct)\n+ Üretim RNG (d||z, m)"] --> KEM["PolyCrypto\nmlkem_secure_wrapper\n(ML-KEM-1024, 100 MHz)"]
    KEM -- "pub_out_* (ek / ct)" --> PUB["Harici Açık Çıkış Portu"]
    KEM -- "sec_out_* (op=0: dk 3168B)" --> DK["Harici dk Portu\n(Encaps/Decaps'ta 0 kilitli)"]
    KEM -. "sec_out_* (op=1,2: ss 32B)\nTAMAMEN DAHİLİ — DIŞ PİN YOK" .-> GCM["AES-256-GCM\naes256_gcm_top\n(key_stream_loader)"]
    AXIS_IN["128-bit AXI-Stream Giriş\n(AAD / Düz Metin / Şifreli Metin)"] --> GCM
    GCM --> AXIS_OUT["128-bit AXI-Stream Çıkış\n(CT / PT + Tag + auth_ok/fail)"]
    Z["sys_zeroize"] -. "Anahtar/GHASH/AES + KEM Sıfırlama" .-> KEM
    Z -.-> GCM
```

- **Paylaşılan Sırrın (`ss`) Sıfır Dış Sızıntısı:**
  - **KeyGen (`op=0`):** `sec_out_*` hattı `dk` (3.168 B) verisini `dk_out_*` portuna yönlendirir; `AES-256-GCM` anahtar yükleyici kapalı kalır (`gcm_key_loaded = 0`).
  - **Encaps (`op=1`) ve Decaps (`op=2`):** 32 byte (256-bit) paylaşılan sır (`ss`) **hiçbir dış pine/bus'a çıkmadan doğrudan dahili kanaldan `aes256_gcm_top`'a** akar (`dk_out_valid = 0`, `dk_out_data = 0`).
  - Herhangi bir KEM `abort` veya `error` (`timeout_fault` / `entropy_fault`) durumunda `key_stream_loader` içindeki kısmi anahtar baytları anında sıfırlanır.
  - **`sys_zeroize`** hem tüm `AES-256-GCM` anahtar/alt-anahtar/GHASH/AES/Tag kayıtlarını tek çevrimde temizler hem de aktifse `mlkem_secure_wrapper` BRAM/yaprak temizliğini tetikler.

### Ölçülen Basys 3 Post-Route Sonuçları (Vivado 2025.2, `xc7a35tcpg236-1` @ 100 MHz)

| Modül / Metrik | Slice LUT | Slice FF | Latch | BRAM Tile | DSP48E1 |
|---|---:|---:|---:|---:|---:|
| `u_mlkem` (`PolyCrypto` ML-KEM-1024) | 10.981 | 2.506 | 0 | 5,0 | 9 |
| `u_aes_gcm` (`AES-256-GCM`) | 2.335 | 3.046 | 0 | 4,5 | 0 |
| `pqc_cnsa2_hybrid_top` bağlantı mantığı | 0 | 3 | 0 | — | 0 |
| **Toplam Hibrit Sistem** | **13.316 / 20.800 (%64,02)** | **5.555 / 41.600 (%13,35)** | **0** | **9,5 / 50 (%19,00)** | **9 / 90 (%10,00)** |

- **Timing (`10,000 ns` / 100,0 MHz):** `WNS = +0,266 ns`, `WHS = +0,098 ns`, `TNS = 0,000 ns` (0 ihlal / 15.178 uç nokta; Tahmini Fmax `~102,7 MHz` — CDC gerektirmeyen tek 100 MHz saat).
- **Güç ve DRC:** **0,258 W** toplam çip içi güç (`0,189 W` dinamik), **0 DRC hatası**.
- **Tam Sistem Basys 3 Kart + USB-UART Bitstream (`pqc_hybrid_basys3_top`):** **14.220 / 20.800 LUT (%68,37)**, **6.563 FF (0 latch)**, **9,5 BRAM**, **9 DSP**, **100,0 MHz kapalı** (`WNS +0,087 ns`, `WHS +0,028 ns`, 0 ihlal / 21.086 uç nokta, `0,295 W`), `write_bitstream` **0 hata / 0 uyarı**.
- Tam raporlar: [reports/fpga_basys3_hybrid_cnsa2_postroute.txt](reports/fpga_basys3_hybrid_cnsa2_postroute.txt) · [reports/fpga_basys3_uart_fullsystem_postroute.txt](reports/fpga_basys3_uart_fullsystem_postroute.txt).

### Basys 3 Canlı USB-UART Kart Demosu (`115200 8N1`)

`rtl/fpga/pqc_hybrid_basys3_top.v`, hibrit sistemi 64-byte RX FIFO'lu akış UART köprüsüyle sarar (`0xA5` çerçeveli komutlar: `0x01 PING`, `0x10 KEM_KEYGEN`, `0x11 KEM_ENCAPS`, `0x12 KEM_DECAPS`, `0x20 GCM_ENCRYPT`, `0x21 GCM_DECRYPT`, `0x30 SYS_ZEROIZE`). Paylaşılan sır `ss` **UART TX hattına asla çıkmaz**.

- **Kart Kontrolleri:** `btnC` (`U18`) = Reset · `btnU` (`T18`) = **Fiziksel Acil Sıfırlama (Panic Zeroize)** — basıldığında tüm gizli anahtar ve BRAM'leri anında temizler.
- **Durum LED'leri:** `led[0]` Yaşam sinyali · `led[1]` KEM hazır · `led[2]` KEM meşgul · `led[3]` Dahili GCM anahtarı (`ss`) yüklü · `led[4]` GCM meşgul · `led[5]` `AUTH_OK` · `led[6]` `AUTH_FAIL` (saldırı/kurcalama uyarısı) · `led[7]` Hata.

```bash
# Basys 3 100 MHz bitstream üretimi (build/basys3_uart_top/pqc_hybrid_basys3.bit)
vivado -mode batch -source scripts/build_basys3_bitstream.tcl -tclargs bitstream

# Canlı PC <-> Basys 3 CNSA 2.0 demosu (veya --mode chat)
pip install pyserial
python scripts/demo_uart_client.py --port COM4 --mode demo
```

### Uçtan Uca XSim Doğrulaması (`tb/tb_pqc_cnsa2_hybrid.sv`)

Canlı **OpenSSL 3.5.4** (`ML-KEM-1024` + `AES-256-GCM`) altın vektörleriyle Vivado 2025.2 XSim üzerinde **7/7 PASS**:
1. **A Tarafı KeyGen:** `ek=1568 B`, `dk=3168 B`, `gcm_key_loaded=0` (`140.012` clock / ~1,40 ms @ 100 MHz).
2. **B Tarafı Encaps(`ek`):** `ss_B` dışa sızmadan doğrudan `AES-256-GCM`'e akar, `ct=1568 B` (`167.445` clock / ~1,67 ms @ 100 MHz).
3. **B Tarafı AES-256-GCM Encrypt:** 22 B AAD + 53 B düz metin → OpenSSL 3.5.4 ile bit-bit eşleşen ciphertext & 128-bit Tag.
4. **`sys_zeroize`:** İçsel `ss_B`, `key_reg`, `H`, GHASH ve Tag kayıtları sıfırlanır.
5. **A Tarafı Decaps(`dk`, `ct`):** `ss_A` doğrudan `AES-256-GCM`'e akar, sıfır dış çıkış (`228.824` clock / ~2,29 ms @ 100 MHz).
6. **A Tarafı AES-256-GCM Decrypt (Geçerli):** Düz metin %100 geri kazanılır, `auth_ok=1, auth_fail=0`.
7. **4 Kurcalama Testi:** GCM Ciphertext, Tag, AAD ve ML-KEM `ct` (sabit zamanlı `228.824` clock implicit rejection `ss_bad` → GCM `auth_fail=1`) tamamı reddedilir.

### Klasör Yapısı

```text
rtl/          pqc_cnsa2_hybrid_top.v + rtl/fpga/ (Basys 3 UART üst modülü, RX/TX PHY, LED'ler, Panic Zeroize)
constraints/  basys3_pqc_hybrid.xdc (Digilent Basys 3 100 MHz saat, UART, butonlar, LED'ler, SPIx4)
tb/           tb_pqc_cnsa2_hybrid.sv, tb_pqc_hybrid_uart.sv + OpenSSL 3.5.4 altın vektörü
scripts/      gen_hybrid_vectors.py, run_checks.py, synth_hybrid_basys3.tcl, build_basys3_bitstream.tcl, demo_uart_client.py
reports/      Basys 3 OOC ve tam-sistem UART bitstream post-route özetleri
```

### Kurulum ve Çalıştırma (Sıfırdan)

#### Gereksinimler
- **Python 3.9+**, **OpenSSL 3.5+**
- **AMD Vivado 2025.2 / XSim**

#### 1. Klonlama ve Uçtan Uca XSim Doğrulaması

```bash
git clone https://github.com/batuhan-elitok/Hardware-Cryptography.git
cd Hardware-Cryptography/PQC_Hybrid_CNSA2
python scripts/run_checks.py --require-rtl
```

#### 2. Basys 3 OOC Sentez ve Place & Route

```bash
vivado -mode batch -source scripts/synth_hybrid_basys3.tcl -tclargs xc7a35tcpg236-1 10.0
```

> Uçtan uca otomatik GitHub Actions CI doğrulaması her push ve Pull Request'te [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) üzerinden çalışır.
