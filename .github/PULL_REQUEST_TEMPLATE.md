## Summary
Briefly describe what this PR changes and why.

## Verification Checklist
- [ ] Local regression passed (`python scripts/verify_all.py` or targeted core suite)
- [ ] Strict Verilator lint clean (no latches, `BLKSEQ`, undriven/multidriven signals)
- [ ] Formal proofs pass (`sby -f`) if wrapper/AXI security logic changed
- [ ] Vivado Post-Route timing/utilization reports updated if RTL timing/area changed
- [ ] Documentation (EN + TR READMEs) updated and 0 broken relative links
- [ ] No untracked build artifacts (`build/`, `*.bit`, `*.dcp`, `*.vvp`, `*.log`) staged
