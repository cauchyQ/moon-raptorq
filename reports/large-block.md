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
