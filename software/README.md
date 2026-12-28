# PQC AXI4-Lite / AXI4-Stream C11 HAL & DMA Integration

[🇬🇧 English](#english) · [🇹🇷 Türkçe](#turkce)

---

<a id="english"></a>
## 🇬🇧 English

### Overview

`include/pqc_axi_hal.h` is a zero-dependency, single-header **C99/C11 Hardware Abstraction Layer (HAL)** for bare-metal RISC-V, MicroBlaze, and ARM/Zynq SoC systems integrating:

- **[`mlkem_axi_wrapper`](../PolyCrypto/rtl/mlkem_axi_wrapper.v)** (`VERSION = 0x02031024`) — NIST FIPS 203 ML-KEM-1024
- **[`mldsa87_axi_wrapper`](../ML_DSA_87/rtl/mldsa87_axi_wrapper.v)** (`VERSION = 0x02040087`) — NIST FIPS 204 ML-DSA-87

Pair the 8-bit AXI4-Stream data ports with **[`axis_dma_32to8` / `axis_dma_8to32`](../PolyCrypto/rtl/axis_dma_adapter.v)** to connect directly to standard 32-bit AXI DMA engines (preserving `tkeep` / `tlast` for non-word-aligned frames such as 4,627-byte ML-DSA-87 signatures ending with `tkeep = 4'b0111`).

### Register Map Summary

| Core | Offset | Register | Access | Fields |
|---|---:|---|---|---|
| **ML-KEM-1024** | `0x00` | `CTRL` | RW | `[0]` START (W1P), `[1]` ABORT_ZEROIZE (W1P), `[3:2]` OP (`0`:KG, `1`:ENC, `2`:DEC, `3`:ZERO) |
| **ML-KEM-1024** | `0x04` | `STATUS` | RO | `[0]` START_READY, `[1]` BUSY, `[2]` DONE_STICKY, `[3]` ERROR_STICKY, `[4]` TIMEOUT_FAULT, `[5]` ENTROPY_FAULT, `[6]` TEST_DET |
| **ML-KEM-1024** | `0x08` | `IRQ_CLEAR` | W1C | `[0]` Clear DONE/ERROR sticky flags |
| **ML-KEM-1024** | `0x0C` | `VERSION` | RO | `0x02031024` |
| **ML-DSA-87** | `0x00` | `CTRL` | RW | `[0]` START (W1P), `[1]` ZEROIZE_REQ (W1P), `[3:2]` OP (`0`:KG, `1`:SIGN, `2`:VER, `3`:ZERO), `[4]` PURE_MODE, `[5]` SIGN_DET |
| **ML-DSA-87** | `0x04` | `STATUS` | RO | `[0]` READY, `[1]` BUSY, `[2]` DONE_STICKY, `[3]` VERIFY_OK, `[4]` ZEROIZED, `[5]` FAULT_LATCHED, `[6]` TEST_DET |
| **ML-DSA-87** | `0x08` | `LENGTHS` | RW | `[7:0]` CTX_LEN (`0..255`), `[20:8]` MSG_LEN (`0..8191`) |
| **ML-DSA-87** | `0x0C` | `IRQ_CLEAR` | W1C | `[0]` Clear DONE_STICKY |
| **ML-DSA-87** | `0x10` | `VERSION` | RO | `0x02040087` |

### Self-Test

```bash
gcc -std=c11 -O2 -Wall -Wextra -Werror -Wpedantic software/tests/test_pqc_axi_hal.c -o test_pqc_axi_hal
./test_pqc_axi_hal
```

---

<a id="turkce"></a>
## 🇹🇷 Türkçe

### Genel Bakış

`include/pqc_axi_hal.h`, bare-metal RISC-V, MicroBlaze ve ARM/Zynq SoC sistemlerinin [`mlkem_axi_wrapper`](../PolyCrypto/rtl/mlkem_axi_wrapper.v) (`0x02031024`) ve [`mldsa87_axi_wrapper`](../ML_DSA_87/rtl/mldsa87_axi_wrapper.v) (`0x02040087`) çekirdeklerini doğrudan kontrol etmesi için sıfır bağımlılıklı tek başlıklı bir **C99/C11 HAL** kütüphanesidir.

8-bit AXI4-Stream veri portları, [`axis_dma_32to8` / `axis_dma_8to32`](../PolyCrypto/rtl/axis_dma_adapter.v) genişlik adaptörleriyle standart 32-bit AXI DMA denetleyicilerine bağlanabilir (`4627` baytlık ML-DSA-87 imzaları gibi 4 bayt katı olmayan çerçevelerde `tkeep = 4'b0111` ve `tlast` korunur).

### Birim Testi

```bash
gcc -std=c11 -O2 -Wall -Wextra -Werror -Wpedantic software/tests/test_pqc_axi_hal.c -o test_pqc_axi_hal
./test_pqc_axi_hal
```
