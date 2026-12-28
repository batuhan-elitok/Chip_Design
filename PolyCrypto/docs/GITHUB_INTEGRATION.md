# GitHub Integration Notes (`Chip_Design`)

`PolyCrypto` is integrated as a first-class hardware module inside the parent [`Chip_Design`](../../README.md) repository alongside `PQC_Hybrid_CNSA2`, `AES-256-GCM`, `AES-128-Pipelined-Hardware-Accelerator`, and `ChaCha20_Poly1305`.

```text
Chip_Design/
  README.md                               # Bilingual EN/TR umbrella README + FPGA PPA comparison
  LICENSE                                 # MIT License
  .gitignore                              # Blocks build/, xsim.dir/, .Xil/, *.bit, *.cache/, *.hw/, *.log
  PolyCrypto/                             # Verified ML-KEM-1024 BRAM core & mlkem_secure_wrapper
    rtl/ model/ tb/ tests/ scripts/ docs/ reports/
  PQC_Hybrid_CNSA2/                       # Verified ML-KEM-1024 + AES-256-GCM CNSA 2.0 hybrid system
  AES-256-GCM/                            # Verified compact AES-256-GCM AEAD core
  AES-128-Pipelined-Hardware-Accelerator/ # Verified 20-stage pipelined AES-128 IP
  ChaCha20_Poly1305/                      # Verified Basys 3 ChaCha20-Poly1305 AEAD core
```

## Repository Hygiene Rules

1. **Single Cumulative Tree:** Update `PolyCrypto/` in place via feature branches and Pull Requests; never commit duplicate version folders or `.zip` archives.
2. **No Build Artifacts:** Never commit Vivado `.runs/`, `.cache/`, `.hw/`, `.sim/`, `.Xil/`, `xsim.dir/`, `.bit`, `.dcp`, `.log`, or `__pycache__/` outputs. Keep only RTL sources, testbenches, reproducible Tcl scripts, and concise text reports.
3. **Fixture Immutability:** `scripts/run_checks.py` verifies frozen test vectors byte-for-byte without mutating tracked files (`LF` line endings enforced via `scripts/vector_io.py`).
4. **Activating GitHub Actions CI:** Ready-to-use CI templates are kept at:
   - `PolyCrypto/docs/ci_workflow_template.yml`
   - `AES-256-GCM/docs/ci_template.yml`
   - `PQC_Hybrid_CNSA2/docs/ci_template.yml`

   To enable automated CI runs on GitHub, grant the `workflow` OAuth scope (`gh auth refresh -h github.com -s workflow`) and place a unified workflow under the repository root `.github/workflows/`.
