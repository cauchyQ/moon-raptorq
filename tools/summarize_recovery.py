"""Validate all recovery shards before producing a deterministic report."""
import argparse
import json
from pathlib import Path

from verify_recovery_rates import table_rows, validate


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("shards", nargs="+", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--trials", type=int, default=8)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    if args.trials < 1 or args.seed < 1:
        parser.error("expected positive trials and seed")
    rows = {}
    for path in args.shards:
        for line in path.read_text(encoding="utf8").splitlines():
            row = json.loads(line)
            k = row["k_prime"]
            if type(k) is not int or k in rows:
                raise ValueError(f"invalid or repeated K'={k}")
            validate(row, k, args.trials, args.seed)
            rows[k] = row
    sizes = table_rows()
    if sorted(rows) != sizes:
        raise ValueError(f"unexpected or missing rows: {sorted(set(rows) ^ set(sizes))}")
    with args.output.open("w", encoding="utf8", newline="\n") as out:
        for k in sizes:
            print(json.dumps(rows[k], separators=(",", ":")), file=out)
    print(f"{len(rows)} rows, {len(rows) * args.trials} trials per overhead")
    for key in ("distinct_failures", "independent_failures", "collision_failures"):
        print(key, [sum(row[key][i] for row in rows.values()) for i in range(3)])


if __name__ == "__main__":
    main()
