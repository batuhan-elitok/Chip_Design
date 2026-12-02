# ChaCha20-Poly1305 FPGA Optimizasyonu

**Hedef platform:** Artix-7 `xc7a35tcpg236-1`  
**Araç:** Vivado 2025.2 

## Baseline ve nihai sürüm karşılaştırması

| Metrik | Baseline | R_FINAL | Değişim |
|---|---:|---:|---:|
| LUT | 5.981 | 5.422 | **-%9,35** |
| FF | 4.296 | 3.776 | **-%12,10** |
| DSP | 28 | 16 | **-%42,86** |
| LUTRAM | 688 | 348 | **-%49,42** |
| BRAM | 0 | 0 | Değişmedi |
| OOC Fmax | 86,96 MHz | 84,50 MHz | -%2,83 |
| 4 KB işlem süresi | 4.246 çevrim | 4.246 çevrim | **Değişmedi** |
| 4 KB throughput @ Fmax | 671,10 Mbps | 652,12 Mbps | -%2,83 |

## Uygulanan yöntemler ve gerekçeleri

1. **Poly1305 veri yolları gerçek matematiksel genişliklere indirildi.**
   64-bit tanımlanan çarpan girişleri gerçek 32x33-bit sınıra çekildi. Amaç
   gereksiz DSP kullanımını azaltmaktı; DSP sayısı 28'den 16'ya indi.

2. **Gereksiz 512-bit ChaCha çıktı yazmaç bankası kaldırıldı.**
   Sonuç zaten AEAD çıktı slotunda tutulduğu için ikinci kayıt katmanına ihtiyaç
   yoktu. Böylece FF kullanımı azaltıldı ve çevrim sayısı korunmuş oldu.

3. **Decrypt verisi giriş sırasında MAC'lenerek `mbuf` kaldırıldı.**
   Ciphertext'in ikinci kez 2x512-bit tamponda saklanması yerine Poly1305 işlemi
   giriş sırasında yapıldı. Bu yöntem LUT ve LUTRAM kullanımını düşürdü.

## Sonuç ve doğrulama

Nihai tasarımda işlem çevrimi değişmeden LUT, FF, DSP ve LUTRAM kaynaklarının
tamamında tasarruf sağlandı. Ham Fmax `%2,83` azalsa da kartın hedef çalışma
frekansı olan **75 MHz** korunmuştur; bu nedenle kart üzerindeki gerçek
throughput baseline ile aynıdır.

- Vivado fonksiyonel regresyonu: **11/11 PASS**
- Bağımsız Python golden model: **6/6 PASS**
- Basys 3 tam implementasyon: **WNS +0,132 ns**, **WHS +0,017 ns**
- Route, DRC ve bitstream üretimi: **Başarılı**

**Genel karar:** R_FINAL, yalnız `%2,83` Fmax farkı karşılığında DSP'de `%42,86`,
LUTRAM'de `%49,42`, FF'de `%12,10` ve LUT'ta `%9,35` tasarruf sağlayan;
75 MHz kart hedefini ve fonksiyonel doğruluğu koruyan en verimli sürümdür.
