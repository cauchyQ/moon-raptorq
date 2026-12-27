"""Replay the recorded ESI streams in Rust using zero RHS to isolate rank."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import json
from pathlib import Path

from reference_oracle import raptorq
from verify_recovery_rates import table_rows, validate


def replay(row):
    k, seed = row["k_prime"], row["seed"]
    state = seed ^ k ^ 0x9E3779B9
    failures = [0, 0, 0]
    independent = [0, 0, 0]
    collisions = [0, 0, 0]
    events = []
    for trial in range(row["trials"]):
        decoder = raptorq.Decoder.with_defaults(k, 1)
        seen = set()
        received = 0
        recovered_at = None
        while len(seen) < k + 2:
            state ^= (state << 13) & 0xFFFFFFFF
            state ^= state >> 17
            state ^= (state << 5) & 0xFFFFFFFF
            esi = state >> 8
            received += 1
            if esi not in seen:
                seen.add(esi)
                if recovered_at is None:
                    data = decoder.decode(esi.to_bytes(4, "big") + b"\x00")
                    if data is not None:
                        if bytes(data) != bytes(k) or len(seen) < k:
                            raise ValueError(f"unexpected Rust output at {k}, {trial}")
                        recovered_at = len(seen)
                if len(seen) >= k and recovered_at is None:
                    failures[len(seen) - k] += 1
            if k <= received <= k + 2:
                independent[received - k] += int(recovered_at is None)
                collisions[received - k] += int(len(seen) < k)
        if recovered_at != k:
            events.append([trial, recovered_at])
    for key, actual in (("distinct_failures", failures), ("independent_failures", independent),
                        ("collision_failures", collisions)):
        if row[key] != actual:
            raise ValueError(f"K={k} {key}: MoonBit {row[key]}, Rust {actual}")
    return {"k_prime": k, "trials": row["trials"], "seed": seed,
            "late_recoveries": events}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, default=Path("reports/recovery-table.jsonl"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--workers", type=int, default=2)
    args = parser.parse_args()
    rows = [json.loads(line) for line in args.input.read_text().splitlines()]
    if [row["k_prime"] for row in rows] != table_rows():
        parser.error("expected all 477 rows in table order")
    for row in rows:
        validate(row, row["k_prime"], 8, 1)
    with ProcessPoolExecutor(args.workers) as pool, args.output.open("x") as stream:
        for result in pool.map(replay, rows):
            print(json.dumps(result, separators=(",", ":")), file=stream, flush=True)
    print("Rust and MoonBit agree at all 477 rows and three overheads")


if __name__ == "__main__":
    main()
