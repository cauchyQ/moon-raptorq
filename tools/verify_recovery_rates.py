"""Shardable RFC 6330 Section 5.8 recovery experiment."""
import argparse
import json
import math
import os
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parents[1]
ESI_SPACE = 1 << 24


def table_rows():
    text = (ROOT / "standard_tables.mbt").read_text(encoding="utf-8")
    table = text.split("let systematic_parameters", 1)[1].split("= [", 1)[1].split("]", 1)[0]
    sizes = [int(k) for k in re.findall(r"^\s*\((\d+),\s*\d+,\s*\d+,\s*\d+,\s*\d+,?\),\s*$", table, re.M)]
    assert len(sizes) == 477 and sizes == sorted(set(sizes)) and sizes[-1] == 56403
    return sizes


def validate(result, k, trials, seed):
    if (result["k_prime"], result["trials"], result["seed"]) != (k, trials, seed):
        raise ValueError(f"unexpected trial identity for K'={k}")
    for key in ("distinct_failures", "independent_failures", "collision_failures"):
        counts = result[key]
        if len(counts) != 3 or any(type(n) is not int or not 0 <= n <= trials for n in counts):
            raise ValueError(f"invalid {key} for K'={k}")
        if counts != sorted(counts, reverse=True):
            raise ValueError(f"failure count increased with overhead for K'={k}")
    for collisions, failures in zip(result["collision_failures"], result["independent_failures"]):
        if collisions > failures:
            raise ValueError(f"unaccounted collisions for K'={k}")


def run(k, trials, seed, binary=None):
    env = {
        **os.environ, "RAPTORQ_RECOVERY_K": str(k),
        "RAPTORQ_RECOVERY_TRIALS": str(trials), "RAPTORQ_RECOVERY_SEED": str(seed),
    }
    output = subprocess.check_output(
        [str(binary.resolve())] if binary else
        ["moon", "run", "cmd/standard-interop", "--release", "--deny-warn"],
        cwd=ROOT, env=env, text=True, encoding="utf-8",
    )
    result = json.loads(output)
    validate(result, k, trials, seed)
    result["k_draw_collision_probability"] = -math.expm1(
        sum(math.log1p(-i / ESI_SPACE) for i in range(k))
    )
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trials", type=int, default=1, help="trials per selected K prime")
    parser.add_argument("--seed", type=int, default=1, help="positive signed 32-bit seed")
    parser.add_argument("--offset", type=int, default=0, help="starting row index")
    parser.add_argument("--stride", type=int, default=1, help="step between selected row indices")
    parser.add_argument("--limit", type=int, help="maximum selected rows")
    parser.add_argument("--output", type=Path, help="also save JSON Lines")
    parser.add_argument("--binary", type=Path, help="prebuilt native standard-interop executable")
    parser.add_argument("--resume", action="store_true", help="validate and reuse completed rows")
    parser.add_argument("--verify-only", action="store_true", help="reject missing or duplicate rows")
    parser.add_argument("--check-pilot", action="store_true", help="reproduce selected recorded pilot rows")
    args = parser.parse_args()
    sizes = table_rows()
    if not (0 < args.trials < (1 << 31) and 0 < args.seed < (1 << 31)
            and 0 <= args.offset < len(sizes) and args.stride > 0
            and (args.limit is None or args.limit > 0)):
        parser.error("invalid trial count or shard")
    selected = sizes[args.offset::args.stride][:args.limit]
    expected = {}
    if args.check_pilot:
        report = ROOT / "reports" / "recovery-pilot.jsonl"
        for line in report.read_text(encoding="utf-8").splitlines():
            row = json.loads(line)
            expected[row["k_prime"], row["trials"], row["seed"]] = row
        if any((k, args.trials, args.seed) not in expected for k in selected):
            parser.error("selected rows, trial count, or seed are outside the recorded pilot")
    completed = {}
    if args.resume or args.verify_only:
        if not args.output:
            parser.error("--output is required")
        if args.output.exists():
            for line in args.output.read_text(encoding="utf-8").splitlines():
                row = json.loads(line)
                k = row["k_prime"]
                if k not in selected or k in completed:
                    raise ValueError(f"unexpected or duplicate K'={k}")
                validate(row, k, args.trials, args.seed)
                completed[k] = row
    elif args.output and args.output.exists() and args.output.stat().st_size:
        parser.error("output already exists, use --resume or a fresh path")
    if args.verify_only and len(completed) != len(selected):
        parser.error(f"only {len(completed)} of {len(selected)} rows verified")
    for k in selected:
        result = completed.get(k) or run(k, args.trials, args.seed, args.binary)
        if args.check_pilot:
            reference = expected[k, args.trials, args.seed]
            for key in ("distinct_failures", "independent_failures", "collision_failures"):
                if result[key] != reference[key]:
                    raise AssertionError(f"K'={k}: {key}: expected {reference[key]}, got {result[key]}")
        if k in completed:
            continue
        line = json.dumps(result, separators=(",", ":"))
        print(line, flush=True)
        if args.output:
            with args.output.open("a", encoding="utf-8") as stream:
                stream.write(line + "\n")


if __name__ == "__main__":
    main()
