# PQC Hybrid CNSA 2.0 — ML-KEM-1024 + AES-256-GCM Hardware System

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

**PQC_Hybrid_CNSA2** integrates our verified **PolyCrypto** NIST FIPS 203 **ML-KEM-1024** post-quantum key encapsulation core (unmodified) with our compact NIST FIPS 197 / SP 800-38D **AES-256-GCM** authenticated encryption core into a single **CNSA 2.0-aligned** FPGA hardware system (`rtl/pqc_cnsa2_hybrid_top.v`). The complete hybrid system fits comfortably on a single **Basys 3 (`xc7a35tcpg236-1`)** FPGA at **71.06% LUT utilization (14,780 / 20,800 LUTs)**, **0 latches**, **0 DRC errors**, and closes post-route timing cleanly in **AMD Vivado 2025.2**.

### Architecture & Hardware Secret Isolation

```mermaid
flowchart LR
    EXT_IN["Public/Cmd In (ek / dk||ct)\n+ Production RNG (d||z, m)"] --> KEM["PolyCrypto\nmlkem_secure_wrapper\n(ML-KEM-1024, untouched)"]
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

### Measured Basys 3 Post-Route Results (Vivado 2025.2, `xc7a35tcpg236-1`)

| Module / Metric | Slice LUTs | Slice FFs | Latches | BRAM Tiles | DSP48E1 |
|---|---:|---:|---:|---:|---:|
| `u_mlkem` (`PolyCrypto` ML-KEM-1024) | 12,433 | 2,279 | 0 | 4.5 | 9 |
| `u_aes_gcm` (`AES-256-GCM`) | 2,348 | 3,046 | 0 | 5.0 | 0 |
| `pqc_cnsa2_hybrid_top` glue | 0 | 3 | 0 | — | 0 |
| **Total Hybrid System** | **14,780 / 20,800 (71.06%)** | **5,328 / 41,600 (12.81%)** | **0** | **9.5 / 50 (19.00%)** | **9 / 90 (10.00%)** |

- **Timing (`30.000 ns` / 33.33 MHz):** `WNS = +0.142 ns`, `WHS = +0.098 ns`, `TNS = 0.000 ns` (Fmax ~33.49 MHz; critical path inside untouched `PolyCrypto` unpipelined 3-DSP Barrett datapath; `AES-256-GCM` runs standalone at 112.22 MHz).
- **Power & DRC:** **0.149 W** total on-chip power (`0.080 W` dynamic), **0 DRC errors**.
- Full report: [reports/fpga_basys3_hybrid_cnsa2_postroute.txt](reports/fpga_basys3_hybrid_cnsa2_postroute.txt).

### End-to-End XSim Verification (`tb/tb_pqc_cnsa2_hybrid.sv`)

Verified against live **OpenSSL 3.5.4** (`ML-KEM-1024` + `AES-256-GCM`) golden vectors in Vivado 2025.2 XSim:

1. **Party A KeyGen:** `ek=1568 B`, `dk=3168 B`, `gcm_key_loaded=0` (`96,372` cycles).
2. **Party B Encaps(`ek`):** `ss_B` flows strictly internally to AES-256-GCM (`dk_out_valid` never asserts), `ct=1568 B` (`105,880` cycles).
3. **Party B AES-256-GCM Encrypt:** 22 B AAD + 53 B plaintext → ciphertext & 128-bit Tag match OpenSSL 3.5.4 bit-for-bit.
4. **Session `sys_zeroize`:** Wipes `key_reg`, `key_stream_loader.key_out`, `H`, GHASH & Tag registers.
5. **Party A Decaps(`dk`, `ct`):** `ss_A` flows strictly internally to AES-256-GCM, zero external outputs (`140,229` cycles).
6. **Party A AES-256-GCM Decrypt (Valid):** Plaintext recovered 100%, `auth_ok=1, auth_fail=0`.
7. **All 4 Tamper Rejections:** 1-bit flip in GCM Ciphertext, Tag, AAD, and ML-KEM `ct` (constant-time `140,229`-cycle implicit rejection `ss_bad` → GCM `auth_fail=1`) all rejected!

### Quick Start

```bash
cd PQC_Hybrid_CNSA2
python scripts/run_checks.py --require-rtl
vivado -mode batch -source scripts/synth_hybrid_basys3.tcl -tclargs xc7a35tcpg236-1 30.0
```

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

**PQC_Hybrid_CNSA2**, doğrulanmış **PolyCrypto** (`ML-KEM-1024`, koduna dokunulmadan) kuantum-sonrası anahtar kapsülleme çekirdeği ile kompakt **AES-256-GCM** kimlik doğrulamalı şifreleme çekirdeğini tek bir **CNSA 2.0** donanım sisteminde (`rtl/pqc_cnsa2_hybrid_top.v`) birleştirir. Birleşik sistem tek bir **Basys 3 (`xc7a35tcpg236-1`)** FPGA üzerine **14.780 / 20.800 LUT (%71,06)**, **5.328 FF (0 latch)**, **9,5 BRAM** ve **9 DSP** ile rahatça sığar ve Vivado 2025.2 Post-Route doğrulamasından sıfır hata ile geçer.

### Donanım Gizlilik İzolasyonu ve Uçtan Uca Doğrulama

- `KeyGen (op=0)` sırasında `dk` (3.168 B) harici `dk_out_*` portuna yönlenir; `AES-256-GCM` anahtar yükleyici kapalıdır.
- `Encaps (op=1)` ve `Decaps (op=2)` sırasında 32 byte (256-bit) paylaşılan sır (`ss`) **hiçbir dış pine/bus'a çıkmadan doğrudan dahili kanaldan `AES-256-GCM`'e** akar (`dk_out_valid = 0`, `dk_out_data = 0`).
- `sys_zeroize` hem tüm `AES-256-GCM` anahtar/GHASH/AES/Tag kayıtlarını tek çevrimde siler hem de aktifse `ML-KEM-1024` çekirdeğini iptal edip BRAM/yaprak temizliğini tetikler.
- `tb_pqc_cnsa2_hybrid.sv` (Vivado 2025.2 XSim + OpenSSL 3.5.4): **A KeyGen → B Encaps → GCM Encrypt → `sys_zeroize` → A Decaps → GCM Decrypt + 4 kurcalama testi (GCM CT, Tag, AAD ve ML-KEM `ct` sabit-zamanlı `140.229` clock implicit rejection)** 7/7 **PASS**.
