# GitHub integration plan

Hedef mevcut `Chip_Design` deposunda tek bir bütün oluşturmak. Bu ZIP bir **PolyCrypto alt projesi** olarak hazırlanmıştır. AES ve ChaCha20-Poly1305 kodlarına dokunulmadı; bu aşamada uzak depoya yükleme yapılmadı.

```text
Chip_Design/
  README.md                  # umbrella README, mevcut içerik korunacak
  <existing AES folder>/     # mevcut gerçek adlar korunacak
  <existing ChaCha folder>/
  PolyCrypto/
    README.md
    rtl/
    model/
    tb/
    tests/
    scripts/
    docs/
    reports/
    legacy/
    .gitignore
  .github/workflows/polycrypto.yml
```

1. ZIP içindeki `PolyCrypto/` klasörünü `Chip_Design/` içine ekle. Daha önceki PolyCrypto sürümleri ayrı klasör yığınları olarak eklenmesin; önceki dosyalar varsa git diff üzerinden güncelle. Git geçmişi, docs/history ve tag'lerle gelişimi izle.
2. `PolyCrypto/.github/workflows/ci.yml` dosyasını deponun kök `.github/workflows/polycrypto.yml` konumuna kopyala. GitHub yalnız depo kökündeki workflow'u algılar. Mevcut başka workflow dosyalarını ezme. Standalone PolyCrypto deposu seçilirse CI yerinde kalabilir.
3. Ana README'ye PolyCrypto bağlantısı ve **development candidate; RTL pending** durumu ekle; AES/ChaCha bilgileri korunmalı. Ana README içeriği burada değiştirilmedi (depo yapısı ve mevcut içerik canlı okunmadı).
4. Yeni dalda `git status`, `git diff --stat`, `git diff --check` ve regression kontrolü yap. Model/RTL sonuçlarını ayır. CI yeşil olmadan doğrulanmış release deme; ilk geçici sürüm için `polycrypto-v0.8b-dev` tag'i kullanılabilir.
5. ZIP, Vivado cache, .runs, .sim, .Xil, build, bitstream, DCP gibi büyük üretilebilir dosyaları repoya koyma. Kaynak, yeniden üretim Tcl, seçilmiş küçük raporlar, ölçüm metadata ve ileride gerekli görselleri tut. IP lisansı henüz seçilmedi; mevcut repo lisansıyla uyum kontrolü yapılmalı.

Önerilen commit: `feat(polycrypto): verify ML-KEM reference against OpenSSL and add NTT dot candidate`

Bu sürümün CI workflow'u testleri çalıştırıp logu artifact olarak kaydedecek şekilde yazıldı; henüz GitHub üzerinde çalıştırılmadı. Uzak depoda işlem yapmak için yetkili erişim gerekir. AES/ChaCha entegrasyonunda ayrı modüllerin bus genişlikleri, handshake, endian, key/nonce ve hata davranışları önce denetlenmelidir.

v0.7: Mevcut PolyCrypto klasörü güncellenirken `rtl/mlkem_*.v`, `model/mlkem_aux.py`, `model/aux_cycle.py`, yeni testbench ve vektörler, raporlar ve dokümanlar eklenir. Eski RTL ve TB kaynakları aynı kalır. `scripts/run_checks.py` yedi bench'i kapsar. Kök workflow'yu manuel diff ile güncelle; ZIP açılırken başka projelerin dosyalarını ezme. OpenSSL baseline opsiyoneldir; CI'da ML-KEM destekli OpenSSL yoksa açık SKIP verir. CI çalışmadan gerçek RTL sonucu iddia edilmez.

## v0.8b update

Tek bir PolyCrypto klasörü üzerinden güncelle. v0.7 kaynakları korundu; 13 aktif RTL ve 8 HDL bench, ML-KEM referans modeli, OpenSSL C oracle, deterministik test vektörü ve dot çekirdeği eklendi. Yeni kök CI Debian trixie ile OpenSSL 3.5+, libcrypto başlıkları ve Icarus kullanır; canlı oracle ve RTL zorunlu. Kök workflow dosyasını diff ile güncelle; CI uzaktan denenmedi. Önceki sürüm klasörleri ve ZIP arşivleri repoya eklenmeyecek. NIST resmi ACVP vektörleri ve FPGA doğrulaması tamamlanmadan v1.0 release yok.

## v0.8c1 update

Single cumulative PolyCrypto tree. Adds 2 RTL files (15 active RTL total), 1 full-system bench (9 total), static schedule generator, ROM interpreter, tests and frozen independent oracle fixtures. Previous RTL and bench sources and previous vectors/models/test files are byte-identical. Preserve parent root workflow placement; existing CI invokes `run_checks.py` with `--require-rtl`, now including the KeyGen bench. Suggested commit: `feat(polycrypto): add shared-resource KeyGen controller candidate and verify schedule`. Suggested development-only tag `polycrypto-v0.8c1-dev`, not release certification. No remote changes. No AES/ChaCha changes.

## v0.8c2 update

Keep a single cumulative `PolyCrypto/` folder; adds Encaps candidate ROM/top, model, tests, fixtures and synthesis script. Existing KeyGen and leaf RTL unchanged. Parent repo workflow still must live at `.github/workflows/polycrypto.yml`, not only inside `PolyCrypto/`; update to capture stderr. Suggested commit: `feat(polycrypto): review baseline and add Encaps schedule and RTL candidate`. Suggested dev-only tag `polycrypto-v0.8c2-dev`. No remote write or CI run performed. No separate version-folder dump, no build/cache. Existing AES and ChaCha untouched. Consolidate resource sharing before final KEM top. Historical docs are retained; REVIEW_v08c2.md supersedes earlier bound interpretation.

## v0.8c3 update

Cumulative single `PolyCrypto/` tree; 19 RTL modules, 11 benches. Existing 67 source/test/vector/legacy files preserved. New Decaps ROM/controller, independent fixtures, chain tests, synthesis Tcl and reports. Update root workflow to keep `--require-rtl --require-oracle`; no remote workflow run or repository write. Suggested commit `feat(polycrypto): add decaps controller candidate and verify KEM ROM chain`; optional dev-only tag `polycrypto-v0.8c3-dev`. No v1.0 tag until release gates pass.

## v0.8d update

Keep a single cumulative `PolyCrypto/` tree. Adds `mlkem_unified_core`, `mlkem_unified_rom`, generator, shared-scratch model, tests and 12th bench. The standalone tops are retained as regression references; use `mlkem_unified_core` as the intended ML-KEM top. Root CI still runs `scripts/run_checks.py --legacy --require-oracle --require-rtl`, now also including the unified bench and structure check. No remote CI run or repo write. Suggested commit: `feat(polycrypto): unify ML-KEM controller and add framed transaction verification`; optional development-only tag `polycrypto-v0.8d-dev`. Do not tag v1.0. No AES/ChaCha changes.

## v0.8d2 update

The ZIP now includes both `PolyCrypto/` and a ready-to-place root `.github/workflows/polycrypto.yml` (identical standalone template remains under PolyCrypto). Merge root workflow rather than overwrite any existing file blindly. CI verifies SHA-256 before/after, records Verilator warnings, requires Icarus and OpenSSL, and checks tracked-file cleanliness. CI is not run remotely yet. Explicit fixture regeneration uses --generate for gen_vectors/test_v06/test_v07/test_dot; ordinary regression compares bytes without editing. Do not commit build/cache or ZIP. No changes to existing AES/ChaCha or remote repository. Suggested commit: `fix(polycrypto): harden verification hygiene and add unified leaf scrub candidate`.
