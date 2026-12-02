# ChaCha20-Poly1305 FPGA Kaynak Teslimi

Bu paket, Artix-7 `xc7a35tcpg236-1` için doğrulanmış ChaCha20-Poly1305 AEAD
tasarımının kaynak, testbench, constraint, rapor ve Vivado proje dosyalarını
içerir. Önerilen Vivado sürümü **2025.2**'dir.

## Hızlı başlangıç

1. ZIP dosyasını normal bir klasöre tamamen çıkartın.
2. `vivado_project/chacha20_poly1305_final.xpr` dosyasını Vivado ile açın.
3. Sentez top modülü `aead_basys3_top` olarak hazır gelir.
4. Varsayılan simülasyon top modülü `tb_aead_verify`'dır. Flow Navigator
   üzerinden **Run Simulation > Run Behavioral Simulation** seçilirse on ana
   AEAD senaryosu çalışır.
5. On bir testbench'in tamamını çalıştırmak için Vivado Tcl Console'a şu
   komutu yapıştırın:

```tcl
source [file join [file dirname [get_property DIRECTORY [current_project]]] scripts run_all_tests.tcl]
```

Beklenen sonuç `REGRESSION_DONE: 11/11 PASS` mesajıdır. Ayrıntılı loglar
`test_results/` klasörüne yazılır.

Bağımsız Python referans modelini çalıştırmak için:

```powershell
python scripts/golden_model.py
```

Beklenen sonuç `GOLDEN_MODEL: 6/6 PASS` mesajıdır.

## Projeyi yeniden oluşturma

`.xpr` dosyası silinirse veya farklı Vivado sürümüne geçirilmek istenirse paket
klasöründe aşağıdaki komut çalıştırılabilir:

```powershell
vivado -mode batch -source scripts/create_project.tcl
```

Betik yalnız paket içindeki göreli yolları kullanır; kullanıcı adına veya eski
bilgisayardaki mutlak dizinlere bağımlı değildir.

## Bitstream üretme

Vivado'da `aead_basys3_top` açıkken **Generate Bitstream** seçilebilir. Paketle
birlikte daha önce doğrulanmış bitstream de
`output/chacha20_poly1305_final.bit` altında verilmiştir.

75 MHz tam sistem implementasyon sonucu:

- 6.646 LUT, 5.295 FF, 16 DSP, 0 BRAM
- Setup WNS: `+0,132 ns`
- Hold WHS: `+0,017 ns`

Core OOC sonucu:

- 5.422 LUT, 3.776 FF, 16 DSP, 348 LUTRAM, 0 BRAM
- Fmax: 84,50 MHz
- 4 KB encrypt: 4.246 çevrim
- Vivado regresyonu: 11/11 PASS
- Bağımsız Python golden model: 6/6 PASS

## Klasör yapısı

- `rtl/`: sentezlenebilir Verilog kaynakları
- `sim/`: Vivado/XSim testbench dosyaları
- `constraints/`: Basys 3 pin ve saat kısıtları
- `vivado_project/`: doğrudan açılabilir Vivado projesi
- `scripts/`: proje oluşturma ve regresyon betikleri
- `reports/`: ölçülmüş timing ve utilization raporları
- `output/`: doğrulanmış bitstream
- `TEST_KAPSAMI.md`: testlerin kısa açıklaması
- `DOGRULAMA_DURUMU.md`: teslim öncesi son kontrol özeti

Kaynak dosyalarındaki Secworks ve Assured AB lisans başlıkları korunmuştur.
