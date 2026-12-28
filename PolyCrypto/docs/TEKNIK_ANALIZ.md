# PolyCrypto — ML-KEM-1024 Donanım Teknik Analizi

Bu belge, `PolyCrypto` çekirdeğinin **ML-KEM-1024 (NIST FIPS 203 / CNSA 2.0)** sürümüne yükseltilmesi, senkron **True Dual-Port BRAM** dönüşümü, **100 MHz Artix-7 pipeline optimizasyonları**, `mlkem_secure_wrapper` güvenlik katmanı ve **Vivado 2025.2 XSim + Basys 3 (`xc7a35tcpg236-1`)** Post-Route doğrulama sonuçlarını özetler.

## 1. Mimari ve Bellek Yapısı
- **Parametre Seti:** ML-KEM-1024 ($n=256$, $q=3329$, $k=4$, $\eta_1=\eta_2=2$, $d_u=11$, $d_v=5$).
- **Mikro-Kod ROM (`mlkem_unified_rom.v`):** 392 adet 60-bit statik komut (`KeyGen: 120`, `Encaps: 125`, `Decaps: 147`), `ROM_RD` durumuyla `instr_r` kayıtlı okuma.
- **Paylaşımlı 5 Donanım Motoru:**
  - `keccak_sponge`: 64-bit lane tamponlu absorb/squeeze (sıfır ekstra çevrim, düşük LUT ve kontrol seti).
  - `mlkem_sampler`: `SampleNTT` + `CBD2` (`RESET_SCRUB=1`).
  - `ntt_core` & `ntt_dot_core (K=4)`: 4 aşamalı DSP48E1 pipeline'lı Barrett çarpıcı (`residue_mul_pipe.v`) + `p10` çıkış kaydı.
  - `mlkem_codec`: 3 aşamalı DSP pipeline'lı encode + kayıtlı decode çıkışı.
- **Senkron TDP BRAM (`dp_bram_sync.v`):**
  - `bytes_ram`: 8192 × 8-bit (`2× RAMB36E1`)
  - `polys_ram`: 2048 × 24-bit `{odd, even}` paketli (`1× RAMB36E1 + 1× RAMB18E1`)
  - `ntt_core/ram` ve `ntt_dot_core/ram`: 256 × 12-bit (`2× RAMB18E1`)
- **Paralel Sıfırlama (`RESET_SCRUB=1`):** İşlem sonu, `abort` veya `reset` durumlarında üst bellek (8192 clock) ve tüm alt birim bellekleri/kayıtları paralel temizlenir.

## 2. Güvenlik Sarmalayıcısı (`mlkem_secure_wrapper.v`)
- Açık çıktılar (`ek`, `ct` → `pub_out_*`) ile gizli çıktılar (`dk`, `ss` → `sec_out_*`) fiziksel olarak ayrılmıştır.
- Üretim modunda (`TEST_DETERMINISTIC=0`) rastgelelik harici veri hattından değil, dahili `rng_valid/ready/data/fault` portundan alınır.
- Kesik/eksik giriş çerçevelerinde `LOAD_TIMEOUT` watchdog otomatik `abort` + `WIPE` tetikler.

## 3. Doğrulama ve Basys 3 Post-Route Ölçümleri (@ 100 MHz)
- **C Aritmetik:** 83.578.371 Barrett / Shift-Add / Montgomery REDC karşılaştırması `PASS`.
- **OpenSSL 3.5.4 Canlı ML-KEM-1024 + ACVP Uyumluluk:** Tüm KeyGen, Encaps, Decaps, `ekCheck`, `dkCheck` ve *implicit rejection* testleri byte-exact `PASS`.
- **Vivado 2025.2 XSim (10/10 Testbench `PASS`) + GitHub Actions CI (Icarus + Verilator `PASS`):** `KeyGen: 140.012` (~1,40 ms), `Encaps: 167.445` (~1,67 ms), `Decaps: 228.824` clock (~2,29 ms; geçerli ve kurcalanmış ciphertext için birebir eşit döngü).
- **Basys 3 (`xc7a35tcpg236-1`) Post-Route (`10,000 ns` / 100 MHz):** `10.942 LUT` (%52,61), `2.487 FF` (%5,98), `5,0 BRAM` (%10,00), `9 DSP48E1` (%10,00), `0,264 W` güç, **100 MHz kapalı** (`WNS +0,336 ns`, `WHS +0,159 ns`, 0 ihlal / 8.717 uç nokta, tahmini Fmax `~103,5 MHz`).
- **Hibrit Sistem (`PQC_Hybrid_CNSA2` = `ML-KEM-1024 + AES-256-GCM`):** Basys 3 üzerinde `13.316 LUT` (%64,02), `5.555 FF`, `9,5 BRAM`, `9 DSP48E1`, `0,258 W`, **100 MHz kapalı** (`WNS +0,266 ns`, tahmini Fmax `~102,7 MHz`).
