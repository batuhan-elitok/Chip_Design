# Security Policy

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Scope & Intended Use

The cryptographic hardware cores in this repository (`ML_DSA_87` ML-DSA-87, `PolyCrypto` ML-KEM-1024, `PQC_Hybrid_CNSA2`, `AES-256-GCM`, `AES-128-Pipelined-Hardware-Accelerator`, and `ChaCha20_Poly1305`) are **academic and engineering RTL prototypes** functionally verified against NIST specifications (FIPS 197, FIPS 203, FIPS 204, SP 800-38D, RFC 8439), OpenSSL 3.5+, Vivado XSim, Icarus Verilog, and FPGA post-route timing closure.

**Important Disclaimers:**
- **No Physical Side-Channel Certification:** While architectural mitigations are implemented (constant-schedule ML-KEM-1024 implicit rejection, constant-time ML-DSA-87 $\tilde{c}$ and GCM tag verification, strict FIPS 204 `HintBitUnpack` validation, isolated internal secret channels, and parallel zeroization), these cores have **not** undergone independent physical power/EM side-channel evaluation (TVLA/DPA) or fault-injection certification.
- **External Validated Entropy Required:** Production deployments of `mlkem_secure_wrapper` and `mldsa87_secure_wrapper` (`TEST_DETERMINISTIC=0`) must connect an externally validated TRNG/DRBG (e.g., NIST SP 800-90A/B/C) to the `rng_*` interface and enforce unique nonces for AES-256-GCM and ChaCha20-Poly1305.
- **No Production Warranty:** Do not deploy uncertified FPGA bitstreams in safety-critical or high-assurance production environments without an independent hardware security audit.

### Reporting a Vulnerability

If you discover a functional cryptographic flaw, key-leakage path, timing discrepancy, or zeroization defect in any core:

1. Please **do not** open a public issue containing exploit details before triage.
2. Report it via GitHub's **Private Vulnerability Reporting** (Security tab) or email `batuhanelitok25@gmail.com` with:
   - Affected module and file path
   - Reproduction steps or test vector (e.g., XSim / OpenSSL mismatch)
   - Expected vs. observed hardware behavior

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Kapsam ve Kullanım Amacı

Bu depodaki kriptografik donanım çekirdekleri (`ML_DSA_87` ML-DSA-87, `PolyCrypto` ML-KEM-1024, `PQC_Hybrid_CNSA2`, `AES-256-GCM`, `AES-128-Pipelined-Hardware-Accelerator` ve `ChaCha20_Poly1305`), NIST standartları (FIPS 197, FIPS 203, FIPS 204, SP 800-38D, RFC 8439), OpenSSL 3.5+, Vivado XSim, Icarus Verilog ve FPGA post-route zamanlama kapanışı ile fonksiyonel olarak doğrulanmış **akademik ve mühendislik RTL prototipleridir**.

**Önemli Uyarılar:**
- **Bağımsız Fiziksel Yan-Kanal Sertifikasyonu Yoktur:** Mimaride sabit-zamanlı ML-KEM-1024 örtük reddi, sabit-zamanlı ML-DSA-87 $\tilde{c}$ ve GCM etiket doğrulaması, katı FIPS 204 `HintBitUnpack` kontrolü, izole gizli anahtar kanalları ve paralel sıfırlama (`zeroize`) bulunmakla birlikte; çekirdekler bağımsız fiziksel güç/EM yan-kanal (TVLA/DPA) veya hata enjeksiyonu testinden geçirilmemiştir.
- **Doğrulanmış Harici Entropi Gereksinimi:** `mlkem_secure_wrapper` ve `mldsa87_secure_wrapper` (`TEST_DETERMINISTIC=0`) üretim kullanımında `rng_*` arayüzüne NIST SP 800-90A/B/C uyumlu bir TRNG/DRBG bağlanmalı ve AES-256-GCM / ChaCha20-Poly1305 için nonce tekilliği garanti edilmelidir.

### Güvenlik Açığı Bildirimi

Herhangi bir çekirdekte kriptografik hata, anahtar sızıntısı, zamanlama sapması veya sıfırlama eksikliği tespit ederseniz, herkese açık bir issue açmadan önce GitHub **Security** sekmesinden özel bildirim oluşturabilir veya `batuhanelitok25@gmail.com` adresine etkilenen modül ve yeniden üretim adımlarıyla ulaşabilirsiniz.
