# Test Kapsamı

Vivado regresyonu aşağıdaki 11 testbench paketini çalıştırır:

1. `tb_chacha_core`: RFC 8439 counter=0 ve counter=1 ChaCha blokları.
2. `tb_poly1305_core`: RFC 8439 Poly1305 MAC vektörü.
3. `tb_aead_setup`: one-time key üretimi ve başlangıç FSM/handshake zinciri.
4. `tb_aead_aad`: 12-byte kısmi AAD ve sıfır doldurma.
5. `tb_aead_aad2`: 20-byte çok bloklu AAD.
6. `tb_aead_text`: 100-byte encrypt, tam ve kısmi bloklar.
7. `tb_aead_text_dec`: 100-byte decrypt ve plaintext geri kazanımı.
8. `tb_aead_rfc`: RFC encrypt, doğru tag ile decrypt ve bozuk tag reddi.
9. `tb_aead_verify`: boş/tam/kısmi veriler ve valid boşlukları dahil 10 senaryo.
10. `tb_aead_throughput`: 64, 256, 1.024 ve 4.096 byte çevrim ölçümü.
11. `tb_aead_uart`: UART protokolü, encrypt/decrypt, bozuk tag ve hata sonrası
    yeniden senkronizasyon.

`scripts/golden_model.py` ayrıca altı bağımsız RFC/kenar durum vektöründe
encrypt, decrypt, tag ve bozuk tag reddini kontrol eder. Beklenen sonuç
`GOLDEN_MODEL: 6/6 PASS` mesajıdır.
