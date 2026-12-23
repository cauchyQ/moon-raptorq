#!/usr/bin/env bash
# Manual Linux native test. The in-memory path needs several GiB of RAM.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p _build
out=$(mktemp -d "$PWD/_build/maximum.XXXXXXXX")
echo "Log directory: $out"
moonc -v 2>&1 | tee "$out/compiler.txt"
moon build cmd/large --release --target native
export RQ_T=65535
LC_ALL=C /usr/bin/time -v _build/native/release/build/cmd/large/large.exe \
  2>&1 | tee "$out/run.log"
grep -Fxq 'PASS K=56403 T=65535 lost=5641 overhead=16' "$out/run.log"
