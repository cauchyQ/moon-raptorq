# Large source block regression (2026-12-22)

MoonBit 1.0.0-rc1+3c0520448, Windows x64, Wasm release.

    moon run cmd/large --target wasm --release
    PASS K=56403 T=1024 lost=5641 overhead=16

Both standard constructors used default limits. The input was 57,756,672 bytes.
Source ESIs divisible by ten were withheld. 5,657 consecutive repair ESIs
starting at 56,403 were supplied. The program compared all 56,403 recovered
symbols byte for byte. The original whole-block RHS required 58,701,824
elements, above the default 16,777,216 element budget. Four passes of at
most 292 bytes per symbol now share the elimination schedule.

This run tested the in-memory API. The stripe callback API is covered by
a separate small forced-stripe test. Neither run certifies simultaneous
K=56,403 and T=65,535 or all erasure patterns. The independent Rust
exchange in standard-interop.json uses T=1. This is a correctness test,
not a latency benchmark.

## Maximum K and T together, 2026-12-23

**PASS** on WSL Ubuntu x86-64, MoonBit 1.0.0-rc1+3c0520448, Native release,
commit 65e6f0a. This separate run used cmd/large with RQ_T=65535.
The isolated build copied the root library and cmd/large and omitted two
unused comparison dependencies from the temporary manifest. The encoder
and decoder used their default limits. No input or symbol was shortened.

- K = 56,403, T = 65,535, total source length = 3,696,370,605 bytes.
- Omitted every tenth ESI starting at zero. Retained 50,762 source symbols
  and supplied 5,657 repair symbols (16 beyond the loss count).
- Compared every recovered symbol with its deterministic source bytes.
  No mismatch or resource error occurred. Process exit code was zero.
- GNU time reported 3:00:51 elapsed and 13,198,356 KiB peak RSS (12.59 GiB).
  This includes source generation, encoding, recovery and verification.
  [Raw output](maximum-time.txt) and [periodic ps samples](maximum-samples.txt)
  record the run. The sample columns are elapsed seconds, RSS in KiB and
  cumulative CPU time. WSL elapsed clocks differed during this run.
  Timing is indicative only. Use GNU time for peak RSS, as sampling misses spikes.

To repeat on Linux with GCC, GNU time and MoonBit installed, run
`bash tools/verify_maximum.sh` from the repository root. Allow substantial RAM
and several hours. This is one loss pattern on Native, not a maximum-size
Rust exchange, a Wasm memory guarantee or a statistical recovery study.

## Recovery evidence audit

Run `python tools/recovery_bounds.py` to recompute all 1,431 rows from the four recorded trial files. CI archives the CSV. The independent-draw and distinct-identifier experiments each use their own family of 477 × 3 one-sided binomial bounds with a Bonferroni correction. The columns are separate because duplicate ESIs reduce the number of equations. Do not interpret either set of bounds as a joint guarantee across both experiments.

At K′ = 56,403 the 104 distinct-identifier trials recorded no failures at any overhead. Even so, the adjusted upper bound is about 0.094 for each overhead. The independent-draw runs failed 104 times at each overhead. These records support a regression check, not a claim of full-table probabilistic compliance.
