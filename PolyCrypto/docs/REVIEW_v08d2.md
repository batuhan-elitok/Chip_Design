# [Historical Audit Log] v0.8d2 — Antigravity Denetimi, Kararlar ve Düzeltmeler

> **Arşiv Notu:** Bu belge v0.8d2 aşamasındaki ara denetim kayıtlarını saklar. Burada açık bırakılan tüm kritik maddeler (senkron TDP BRAM dönüşümü, ML-KEM-1024 yükseltmesi, `mlkem_secure_wrapper` gizli/açık kanal ayrımı + RNG + watchdog, 10/10 Vivado 2025.2 XSim doğrulaması, Basys 3 Post-Route sentezi ve `PQC_Hybrid_CNSA2` AES-256-GCM entegrasyonu) tamamlanmıştır. Güncel sonuçlar için bkz. [README.md](../README.md) ve [TEKNIK_ANALIZ.md](TEKNIK_ANALIZ.md).

Girdi: v0.8d ZIP ve kullanıcının paylaştığı [orijinal Antigravity raporu](ANTIGRAVITY_REVIEW_ORIGINAL.txt). Öncelik: doğruluğu korumak ve çalışan v1.0'a ulaşmak. Raporun ölçülmemiş FPGA kaynak/frekans tahminleri ölçüm olarak kabul edilmedi. Değişiklikler v0.8d'den türetilmiş ayrı bir adaydır.

| Bulgu | Karar ve durum |
|---|---|
| Kritik 01 — Asenkron çok portlu bellek | Katılıyorum, v1 öncesi açık. Mevcut byte/poly bankaları gerçekten asenkron okunuyor. 24 bit çift paketli TDP ve senkron okuyucu için mikrokomutların READ/EXEC/WRITE çevrimleri, eşzamanlı akışlar ve çakışma kuralları ayrı tasarlanmalı. Mevcut HDL çalıştırılmadan tüm bellek yolunu aynı yamada değiştirmedim. Fiziksel BRAM sayısı, FF ve Fmax tahminleri henüz ölçülmedi. |
| Kritik 02 — Keccak padding | 1600 bit değişken kaydırmalı pad_mask kaldırıldı; sabit byte dilimlerine koşullu XOR. Son byte iki XOR'u tek atamada birleştirir. Absorb/squeeze dinamik byte erişimi hâlâ mevcut. 1536 matematiksel eşdeğerlik kontrolü PASS; RTL/sentez bekliyor. |
| Kritik 03 — Leaf zeroization | Aktif unified top için NTT, dot ve sampler'da RESET_SCRUB=1. Reset sonrası 256 adres sıralı yazma, veri kayıtları resetle temizlenir. Parent ilk WIPE kenarında çocukları resetler, sonra scrub paralel devam eder. Parent terminal ancak kendi wipe tamamlanıp bütün çocuklar hazır olunca çıkar. TB her alt RAM hücresini, veri kayıtlarını, sponge state ve codec buffer'ını denetler. HDL henüz çalıştırılmadı. Eski bağımsız top ve wrapper için RESET_SCRUB varsayılanı 0: eski çevrim sözleşmesi korunur; bu eski top'lar güvenli üretim adayı değildir. |
| Kritik 04 — HDL kanıtı | Araç yok; kurulum denemesi başarısız. Zorunlu kapı exit 2. Kök GitHub Actions workflow'u pakete eklendi; Icarus ve Verilator lint kurulum/çalıştırma adımları hazır, uzak koşum yapılmadı. Lint uyarıları henüz kapanma kriteri değil, kaydedilir; gerçek lint hata durumunda CI başarısız. Yosys/BRAM ölçümü sonraki aşama. |
| Kritik 05 — Entropi, gizli/açık çıkış, watchdog, DPA | Gerçek ürün için haklı. V1 öncesi güvenilir entropi arayüzü, güvenli secret sink, açık çerçeve timeout/cancel sözleşmesi ve anahtar ömrü gereklidir. Şimdiki deterministik tek çıkışlı test top'a güvenlik iddiası eklenmedi. DPA/EM maskelemesi için bağımsız analiz gerekir; deneysel sertleştirme v1 sonrasında. SampleNTT açık rho'ya bağlı süre değişimini gizli veri sızıntısı kanıtı saymıyorum. |
| Yüksek 06 — Sentez saat kısıtı | 8 Tcl dosyasının tümünde XDC sentez öncesine alındı. AMD UG903 OOC önerisine uygun read_xdc -mode out_of_context. Tcl mock 51 synth invocation ile XDC içeriği/sırası test edildi. Gerçek Vivado çalışmadı. |
| Yüksek 07 — Abort/reset handshake | Endişe geçerli, ancak mevcut arayüz AXI4-Stream değil, açık iptal sözleşmeli özel akış. Sadece gating kaldırılırsa abort kenarında dış alıcı bir beat kabul etmiş sayabilir. Bu nedenle dış valid/ready davranışını tek başına değiştirmedim. AXI köprüsünde senkron cancel, staging ve commit birlikte tasarlanacak. Child reset artık abort sinyaline doğrudan bağlı değil; parent WIPE girişinde uygulanır. |
| Yüksek 08 — Testler fixture yazıyor | 7 yeniden üretilen fixture varsayılan olarak byte-exact karşılaştırılır, üzerine yazılmaz. --generate ile açık üretim, UTF-8/LF byte yazımı. Diğer açık generator yazımları da LF. .gitattributes, manifest doğrulayıcı ve CI diff kontrolü eklendi. Windows çalıştırılmadı; CRLF reddi temp testinde taklit edildi. |
| Yüksek 09 — RTL hijyeni | Unified NTT FETCH load_ready kontrolü eklendi. default_nettype none, task/NBA yeniden düzenlemesi ve basecase zamanlama düzenlemesi gerçek lint/simülasyonla ayrı yamaya bırakıldı; task içinde NBA kullanımı tek başına sentez hatası kanıtı değil. |
| Yüksek 10 — Testbench taşınabilirlik | tb_residue.v -> .sv ve runner referansı düzeltildi. Diğer integer part-select ve force önerileri simülatör geri bildirimi olmadan değiştirilmedi. Full regresyon CI zorunlu; smoke full testin yerine geçmez. |
| Orta 11 — Performans | Ölçümden önce 3x–6x hız artışı taahhüt edilemez. NTT pipeline, 64-bit wipe, overlap ve geniş codec deneyleri v1 sonrası. BRAM dönüşümü ise sentezlenebilirlik için v1 öncesi. |
| Orta 12 — Decaps key check | ACVP resmi vektörleri ve FIPS girdi sözleşmesi ile incelenecek. Şu anda gömülü ek doğrulaması ek sıkı kontrol; negatif test sonucu alınmadan kaldırılmadı. |
| Orta 13 — Bakım | Tek PolyCrypto ağacı korunuyor. Üç eski top, ROM ve testleri regresyon referansı olarak tutuldu. Doğrulama geçince legacy ayrımı ve Tcl birleştirme. Kök workflow doğrudan paket içinde hazır. Parametrik 512/1024 v1 sonrası. |

## Sonraki kapı sırası

1. Gerçek HDL/lint (önce mevcut aday ve tüm bench'ler); hata varsa düzelt, tekrar çalıştır.
2. BRAM dönüşümü: senkron bellek port sözleşmesi, NTT/DOT çift paketli bankaların adres/doğruluk analizi; ardından gerçek sentez ve post-route. Hedef cihaz belirlenmeden BRAM sayısı veya Fmax sonucu verilmez.
3. ACVP model+RTL, gizli çıktı/entropi/watchdog, tam zeroization ve reset/abort protokolü.
4. AES/ChaCha entegrasyonu, timing/FPGA ve v1 kabul testleri. Alternatif performans mimarileri sonra.

AMD UG903 referansı: https://docs.amd.com/r/en-US/ug903-vivado-using-constraints/Out-of-Context-Constraints
