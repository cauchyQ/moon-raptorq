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


def run(k, trials, seed):
    env = {
        **os.environ, "RAPTORQ_RECOVERY_K": str(k),
        "RAPTORQ_RECOVERY_TRIALS": str(trials), "RAPTORQ_RECOVERY_SEED": str(seed),
    }
    output = subprocess.check_output(
        ["moon", "run", "cmd/standard-interop", "--release", "--deny-warn"],
        cwd=ROOT, env=env, text=True, encoding="utf-8",
    )
    result = json.loads(output)
    assert result["k_prime"] == k and result["trials"] == trials and result["seed"] == seed
    for key in ("distinct_failures", "independent_failures", "collision_failures"):
        assert len(result[key]) == 3 and all(0 <= n <= trials for n in result[key])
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
    for k in selected:
        result = run(k, args.trials, args.seed)
        if args.check_pilot:
            reference = expected[k, args.trials, args.seed]
            for key in ("distinct_failures", "independent_failures", "collision_failures"):
                if result[key] != reference[key]:
                    raise AssertionError(f"K'={k}: {key}: expected {reference[key]}, got {result[key]}")
        line = json.dumps(result, separators=(",", ":"))
        print(line, flush=True)
        if args.output:
            with args.output.open("a", encoding="utf-8") as stream:
                stream.write(line + "\n")


if __name__ == "__main__":
    main()
