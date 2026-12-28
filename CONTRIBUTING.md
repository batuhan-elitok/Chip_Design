# Contributing to Hardware Cryptography

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

Contributions, bug fixes, formal properties, SoC drivers, and physical FPGA bring-up reports are welcome.

### Workflow
1. Fork or branch from `main` using a descriptive branch name (`feat/...`, `fix/...`, `docs/...`).
2. Keep RTL strictly synthesizable (Verilog-2001 / SystemVerilog), latch-free, and clean under Verilator (`-Wall`, no fatal hardware warnings).
3. Run local verification before opening a Pull Request:
   ```bash
   python scripts/verify_all.py
   ```
4. For security-critical wrapper changes, run SymbiYosys formal checks (`sby -f formal/mlkem_wrapper.sby` and `sby -f formal/mldsa87_wrapper.sby`) or confirm the **Formal Security Proofs & C11 HAL** CI job passes on your PR.
5. Do not commit Vivado build outputs (`build/`, `*.dcp`, `*.jou`, `*.log`, `*.bit`, `*.vvp`); preserve all third-party license headers listed in [NOTICE](./NOTICE).

### Security Disclosures
Do **not** open public issues for security vulnerabilities or secret-leakage paths. Follow [SECURITY.md](./SECURITY.md).

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

Hata düzeltmeleri, formal güvenlik özellikleri, SoC sürücüleri ve fiziksel FPGA kart doğrulama kayıtları memnuniyetle kabul edilir.

### Katkı Akışı
1. `main` dalından açıklayıcı bir dal açın (`feat/...`, `fix/...`, `docs/...`).
2. RTL kodunun sentezlenebilir, 0-latch ve Verilator sıkı lint kontrollerinden temiz geçmesine dikkat edin.
3. Pull Request açmadan önce yerel doğrulamayı çalıştırın:
   ```bash
   python scripts/verify_all.py
   ```
4. Güvenlik sarmalayıcılarını etkileyen değişikliklerde SymbiYosys formal kanıtlarının ve CI üzerindeki tüm 7 işin yeşil geçtiğini doğrulayın.
5. Derleme çıktılarını (`build/`, `*.dcp`, `*.log`, `*.bit`, `*.vvp`) depoya eklemeyin; [NOTICE](./NOTICE) içindeki üçüncü parti lisans atıflarını koruyun.

### Güvenlik Bildirimleri
Güvenlik açıkları veya anahtar sızıntısı şüphesi için herkese açık issue açmayın; [SECURITY.md](./SECURITY.md) yolunu izleyin.
