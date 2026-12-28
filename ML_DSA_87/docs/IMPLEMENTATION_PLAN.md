# ML-DSA-87 (NIST FIPS 204) FPGA Hardware Core — Implementation Plan

> **Target Repository:** `Hardware-Cryptography/ML_DSA_87/`  
> **Standard:** NIST FIPS 204 — Module-Lattice-Based Digital Signature Standard (`ML-DSA-87`, NIST Security Category 5, CNSA 2.0)  
> **Target FPGA:** Digilent Basys 3 (`xc7a35tcpg236-1` — 20,800 LUTs, 50 BRAM36 / 100 BRAM18, 90 DSP48E1)  
> **Target Clock:** **100 MHz** (10.0 ns period, Post-Route closed from Day 1)  
> **Verification Toolchain:** Pure Python FIPS 204 Golden Model, OpenSSL 3.5.4 Live Oracle, GCC MinGW64 C Exhaustive Arithmetic Tests, AMD Vivado 2025.2 XSim, Icarus Verilog (`iverilog -g2012`), Verilator Lint.

---

## 1. NIST FIPS 204 `ML-DSA-87` Parameter Set

| Parameter | Value | Hardware Implication |
|---|---:|---|
| Modulus $q$ | $8{,}380{,}417 = 2^{23} - 2^{13} + 1$ (`0x7FE001`) | 23-bit Solinas prime; $2^{23} \equiv 2^{13} - 1 \pmod q$ |
| Ring dimension $n$ | $256$ | 256-coeff polynomials stored in 24-bit BRAM words |
| Primitive 512th root $\zeta$ | $1753 \pmod q$ | 256-entry registered twiddle ROM (`256 × 23-bit`) |
| $n^{-1} \bmod q$ | $8{,}347{,}681$ | Applied inside final INTT pass |
| Matrix dimensions $(k, \ell)$ | $(8, 7)$ | $\hat{A}$ (`8×7`) streamed on-the-fly, never stored |
| Dropped bits $d$ | $13$ | `Power2Round`: $t_1$ (10-bit), $t_0$ (13-bit signed) |
| Challenge weight $\tau$ | $60$ | `SampleInBall`: 60 non-zero $\pm 1$ coeffs |
| Collision strength $\lambda$ | $256$ | $\tilde{c}$ length = $\lambda / 4 = 64$ bytes |
| Mask range $\gamma_1$ | $2^{19} = 524{,}288$ | `z` packed 20 bits/coeff (640 B/poly) |
| Low-order rounding $\gamma_2$ | $(q - 1) / 32 = 261{,}888$ | $2\gamma_2 = 523{,}776 = 2^{19} - 2^9$ (zero-DSP Decompose!) |
| Secret bound $\eta$ | $2$ | `s1, s2` in $[-2, 2]$, packed 3 bits/coeff (96 B/poly) |
| $\beta = \tau \cdot \eta$ | $120$ | Rejection bounds $\gamma_1 - \beta = 524{,}168$, $\gamma_2 - \beta = 261{,}768$ |
| Max hint weight $\omega$ | $75$ | Hint vector `h` encoded in $\omega + k = 83$ bytes |
| Public key `pk` | **2,592 B** | $\rho$ (32 B) $\parallel$ `t1` ($8 \times 320$ B) |
| Secret key `sk` | **4,896 B** | $\rho$ (32) $\parallel K$ (32) $\parallel tr$ (64) $\parallel s_1$ (672) $\parallel s_2$ (768) $\parallel t_0$ (3328) |
| Signature `sig` | **4,627 B** | $\tilde{c}$ (64) $\parallel z$ (4480) $\parallel h$ (83) |

### FIPS 204 Message Encoding & Signing Modes
- **Pure ML-DSA (OpenSSL 3.5.4 default):** $M' = \text{0x00} \parallel \text{len}(\text{ctx}) \parallel \text{ctx} \parallel M$ (default empty context $\to$ prefix `0x00, 0x00`).
- **Internal ML-DSA (FIPS 204 ACVP):** $M' = M$ directly (bypassing domain prefix).
- **Deterministic vs. Hedged Signing:** `rnd = 32 × 0x00` (deterministic) or `rnd = 32 B` from external TRNG/DRBG (hedged).

---

## 2. 100 MHz Microarchitecture (PolyCrypto Lessons Applied from Day 1)

### 2.1 Pipelined 23-bit Solinas Modular Multiplier (`solinas_mul_pipe`)
For $a, b \in [0, q - 1]$, $P = a \cdot b < q^2 < 2^{46}$:
$$P = P_0 + P_1 2^{23} + P_2 2^{33} + P_3 2^{43}$$
where $P_0 = P[22:0]$, $P_1 = P[32:23]$, $P_2 = P[42:33]$, $P_3 = P[45:43]$. Using $2^{23} \equiv 2^{13} - 1 \pmod q$:
$$S = P_0 + (P_1 + P_2 + P_3) \cdot 2^{13} - (P_2 + P_3) \cdot 2^{10} - P_3 \cdot 2^{20} - (P_1 + P_2 + P_3)$$
- **Stage 1–2:** Split $23 \times 23$ multiply across **2 DSP48E1** slices (`17×23` + `6×23`, internal `MREG`/`PREG` registers) $\to$ registered 46-bit $P$.
- **Stage 3:** Exact Solinas fold 1 $\to$ signed 26-bit $S \in (-2q, 4q)$.
- **Stage 4:** Signed top-bit fold ($h = S[25:23] \to h(2^{13}-1)$) + final canonical selection $\in [0, q-1]$.
- **Advantages over Montgomery:** Only **2 DSP48E1** (vs. 6 DSP48E1), **zero** Montgomery domain conversion ($R, R^2$), works directly on canonical $[0, q-1]$ operands in NTT, INTT, and pointwise MAC, and easily meets 100 MHz on Artix-7.

### 2.2 Division-Free Hardware `Decompose` ($\gamma_2 = (q-1)/32$)
Because $2\gamma_2 = 523{,}776 = 2^{19} - 2^9$ and $q - 1 = 16 \cdot (2\gamma_2)$:
1. $a_1' = (r + 127) \gg 7$
2. $a_1'' = (a_1' \cdot 1025 + 2^{21}) \gg 22$ (note $a_1' \cdot 1025 = (a_1' \ll 10) + a_1'$ — zero DSP!)
3. $r_1 = a_1'' \ \& \ 15$
4. $r_0 = r - ((r_1 \ll 19) - (r_1 \ll 9))$
5. If $r_0 > (q - 1)/2$, $r_0 \leftarrow r_0 - q$.
Verified exhaustively over all $8{,}380{,}417$ residues in C (`tests/exhaustive_arith.c`) against FIPS 204 Algorithm 36.

### 2.3 Synchronous TDP BRAM Memory Map (UG901 `WRITE_FIRST`)
All polynomial and byte memories use `dp_bram_sync.v` (no async array reads, no reset on memory arrays).

- **`poly_mem` (`16,384 × 24-bit` = 64 polynomial slots, 12 BRAM36):**
  - `0..6` (7): $\hat{s}_1[0..6]$ (cached in NTT domain during Sign rejection loop)
  - `7..14` (8): $\hat{s}_2[0..7]$ (cached in NTT domain during Sign rejection loop)
  - `15..22` (8): $\hat{t}_0[0..7]$ (cached in NTT domain during Sign rejection loop)
  - `23..30` (8): $w[0..7]$ / $t[0..7]$ / $w'_{\text{approx}}[0..7]$
  - `31..37` (7): $y[0..6]$ / $z[0..6]$ (cached during Sign rejection loop)
  - `38..45` (8): $h[0..7]$ / $r_0[0..7]$ / $t_1[0..7]$
  - `46` (1): $\hat{c}$ (NTT of `SampleInBall`)
  - `47` (1): $\hat{A}_{i,j}$ (on-the-fly streaming element)
  - `48..49` (2): `acc` / `tmp` scratchpads
- **`byte_mem` (`16,384 × 8-bit` = 16 KB, 4 BRAM36):**
  - Stores `pk` (2,592 B), `sk` (4,896 B), `sig` (4,627 B), `w1_packed` (1,024 B), `mu`/`rho`/`K`/`tr`/`rho_prime`/`c_tilde`, and message buffer (streamable or buffered).
- **Estimated Basys 3 Budget:** ~13,000–16,000 LUTs (62–77%), ~17–19 BRAM36 (34–38%), ~4–6 DSP48E1 (4–7%) @ 100 MHz.

### 2.4 Security Wrapper (`mldsa87_secure_wrapper`)
- **Channel Isolation:** Public outputs (`pk`, `sig`, `verify_ok`) routed strictly to `pub_out`; secret key (`sk`) routed strictly to `sec_out`.
- **Entropy & Policy:** Production `TEST_DETERMINISTIC = 0` default requires external TRNG/DRBG on `rng_valid / rng_data / rng_fault` for KeyGen seed $\xi$ and Hedged Sign `rnd` (deterministic signing also selectable via control flag).
- **Parallel Zeroization:** On reset, abort, `rng_fault`, or post-operation completion, parallel sweep clears `poly_mem`, `byte_mem`, `keccak_sponge` state, and all key/nonce registers.

---

## 3. Four-Phase Execution Roadmap

| Phase | Scope | Verification Gate |
|---|---|---|
| **Phase 1** | Implementation plan, Pure Python FIPS 204 `ML-DSA-87` golden model (`KeyGen`, `Sign` det/hedged + rejection loop, `Verify`), live OpenSSL 3.5.4 byte-exact cross-check, C 23-bit Solinas + `Decompose`/`Power2Round`/`Hint` exhaustive tests | Python vs. OpenSSL 3.5.4 byte-exact PASS (KeyGen `pk`/`sk`, Sign 4627 B `sig`, Verify + tamper reject); C exhaustive PASS (`gcc -O3 -Werror`) |
| **Phase 2** | RTL leaf engines (`dp_bram_sync`, `keccak_round/sponge`, `mldsa_mod_arith`, `mldsa_twiddle_rom`, `mldsa_ntt_core`, `mldsa_sampler`, `mldsa_aux`, `mldsa_codec`) + SystemVerilog unit testbenches | 100% XSim & Icarus Verilog unit TB PASS (with XSim log `Fatal:/ERROR:/FAIL` guard) |
| **Phase 3** | Unified BRAM `mldsa87_unified_core` (`KeyGen`, `Sign` w/ rejection loop, `Verify`) + `mldsa87_secure_wrapper` (channel separation, RNG fault, parallel zeroize) + end-to-end vector testbenches | Full KeyGen/Sign/Verify OpenSSL 3.5.4 vector PASS on XSim & Icarus + Verilator clean lint |
| **Phase 4** | Vivado 2025.2 Basys 3 (`xc7a35tcpg236-1`) Post-Route 100 MHz timing closure, GitHub Actions 6th CI job, bilingual EN/TR `ML_DSA_87/README.md` + root `Hardware-Cryptography/README.md` PPA update, PR merge | Post-Route `WNS >= 0` @ 100 MHz, 6/6 green GitHub Actions CI, clean PR merge |

---

## 4. Verified Final Post-Route Signoff (`v1.3.0`)

All 4 phases completed and verified on **Digilent Basys 3 (`xc7a35tcpg236-1`) @ 100 MHz** (AMD Vivado 2025.2, top: `mldsa87_secure_wrapper`, `TEST_DETERMINISTIC = 0`):

- **Slice LUTs:** `11,611` (55.82%) | **Slice FFs:** `3,346` (8.04%, `0` latches)
- **Block RAM Tiles:** `16.5` (33.00% — `16 RAMB36` + `1 RAMB18`) | **DSP48E1:** `2` (2.22%)
- **Timing:** `WNS = +0.045 ns`, `TNS = 0.000 ns`, `WHS = +0.125 ns`, `THS = 0.000 ns` (`0 / 8,908` failing endpoints)
- **Power:** `0.292 W` (`0.223 W` dynamic / `0.070 W` static)
- **Verification:** C exhaustive (`8,380,417/8,380,417` + `61.9M+` Solinas), OpenSSL 3.5+ live oracle, **9/9 Vivado XSim**, **9/9 Icarus Verilog**, Verilator lint, **6/6 Green GitHub Actions CI**.

