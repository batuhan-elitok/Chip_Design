# GitHub Integration Notes (`Hardware-Cryptography`)

`PolyCrypto` is integrated as a first-class hardware module inside the parent [`Hardware-Cryptography`](../../README.md) repository alongside `ML_DSA_87`, `PQC_Hybrid_CNSA2`, `AES-256-GCM`, `AES-128-Pipelined-Hardware-Accelerator`, and `ChaCha20_Poly1305`.

```text
Hardware-Cryptography/
  .github/workflows/ci.yml                # Live unified 6-core GitHub Actions hardware CI
  README.md                               # Bilingual EN/TR umbrella README + PPA table + Mermaid diagram
  LICENSE                                 # Apache License 2.0
  NOTICE                                  # Third-party BSD 2-Clause RTL attributions (ChaCha20_Poly1305)
  SECURITY.md                             # Bilingual cryptographic scope & vulnerability reporting policy
  .gitignore                              # Blocks build/, xsim.dir/, .Xil/, *.bit, *.cache/, *.hw/, *.log
  ML_DSA_87/                              # Verified 100 MHz FIPS 204 ML-DSA-87 digital signature core + Basys 3 UART
  PolyCrypto/                             # Verified 100 MHz ML-KEM-1024 BRAM core & mlkem_secure_wrapper
    rtl/ model/ tb/ tests/ scripts/ docs/ reports/
  PQC_Hybrid_CNSA2/                       # Verified 100 MHz ML-KEM-1024 + AES-256-GCM CNSA 2.0 hybrid system
  AES-256-GCM/                            # Verified 100 MHz compact AES-256-GCM AEAD core
  AES-128-Pipelined-Hardware-Accelerator/ # Verified 20-stage pipelined AES-128 IP
  ChaCha20_Poly1305/                      # Verified Basys 3 ChaCha20-Poly1305 AEAD core
```

## Repository Hygiene Rules

1. **Single Cumulative Tree:** Update `PolyCrypto/` in place via feature branches and Pull Requests; never commit duplicate version folders or `.zip` archives.
2. **No Build Artifacts:** Never commit Vivado `.runs/`, `.cache/`, `.hw/`, `.sim/`, `.Xil/`, `xsim.dir/`, `.bit`, `.dcp`, `.log`, or `__pycache__/` outputs. Keep only RTL sources, testbenches, reproducible Tcl scripts, and concise text reports.
3. **Fixture Immutability:** `scripts/run_checks.py` verifies frozen test vectors byte-for-byte without mutating tracked files (`LF` line endings enforced via `scripts/vector_io.py`).
4. **Live GitHub Actions CI:** Automated verification across all 5 cores runs on every push and Pull Request to `main` via [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) (`Verilator` lint, GCC exhaustive checks, Python models, OpenSSL 3.5+ live oracle, ACVP conformance, and Icarus Verilog RTL simulations).
