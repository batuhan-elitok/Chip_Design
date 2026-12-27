# PolyCrypto v0.8d2 — denetim düzeltmeleri

Bu sürüm bir doğrulama/hijyen ve aktif KEM çekirdeğinde mantıksal sıfırlama adayıdır. Antigravity değerlendirmesinin tamamı ve bulgu bazlı kararlar [REVIEW_v08d2.md](REVIEW_v08d2.md) içinde. Eski v0.8d analizi history altında. Matematiksel algoritma, 269 mikrokomut, harici byte arayüzü ve 5 ortak alt birim korunmuştur.

- NTT/dot/sampler için 256 kelimelik scrub, aktif unified top'ta etkin. 3 × 256 × 12 = 9216 bit alt RAM ayrıca temizlenir; 84992 bit üst belleğin nominal 6016 clock wipe süresine paralel çalışması hedeflenir. Bu hesap kaynak ölçümü değildir. Reset sonrasında temizliğin tamamlanması için saat ve reset release gerekir. Terminal tamamlanması tüm leaf ready sinyalleriyle koşulludur. Eski bağımsız kontrolcüler aynı varsayılan davranıştadır, güvenli üretim hedefi değildir.
- Keccak PAD explicit 1600-bit barrel shift yerine sabit dilim XOR; aynı byte durumu birleşik. Dinamik byte erişimleri duruyor.
- Vektör doğrulaması artık salt okunur; yanlış CRLF veya bozulma hata verir. 8 Tcl betiğinde saat kısıtı sentezden önce.
- Gerçek HDL, Vivado, BRAM inference, WNS, güç, fiziksel zeroization ve yan kanal analizi açık kapıdır. Python/Tcl mock bu kapıları kapatmaz.

Raporlar: [odaklı test](../reports/review_focused_v08d2.txt), [genel regresyon](../reports/run_checks_v08d2.txt), [zorunlu RTL kapısı](../reports/strict_gate_v08d2.txt).
