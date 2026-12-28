"""Simultaneous one-sided failure bounds for the recorded recovery trials."""
from functools import cache
import json
import math
from verify_recovery_rates import ROOT, table_rows, validate


@cache
def upper(n, failures, alpha):
    """Invert the lower binomial tail using log probabilities."""
    if failures == n:
        return 1.0
    if failures == 0:
        return -math.expm1(math.log(alpha) / n)
    lo, hi = 0.0, 1.0
    for _ in range(52):
        p = (lo + hi) / 2
        q = math.log1p(-p)
        terms = [n * q]
        for i in range(failures):
            terms.append(terms[-1] + math.log((n - i) / (i + 1)) + math.log(p) - q)
        peak = max(terms)
        if peak + math.log(sum(math.exp(x - peak) for x in terms)) > math.log(alpha):
            lo = p
        else:
            hi = p
    return hi


def main():
    sizes = table_rows()
    totals = {k: [0, 0, 0, 0] for k in sizes}
    for name, n, seed, keys in [
        ("table", 8, 1, sizes),
        ("confirmation", 32, 20261227, sizes),
        ("deep", 4096, 20261228, sizes[:16]),
    ]:
        path = ROOT / "reports" / f"recovery-{name}.jsonl"
        with path.open(encoding="utf8") as source:
            for k, line in zip(keys, source, strict=True):
                row = json.loads(line)
                validate(row, k, n, seed)
                totals[k][0] += n
                for i, count in enumerate(row["independent_failures"], 1):
                    totals[k][i] += count
    alpha = 0.05 / (3 * len(sizes))
    print("k_prime,trials,overhead,failures,upper95,below_threshold")
    for k, (n, *counts) in totals.items():
        for i, limit in enumerate((0.01, 0.0001, 0.000001)):
            bound = upper(n, counts[i], alpha)
            print(f"{k},{n},{i},{counts[i]},{bound:.12g},{int(bound < limit)}")


if __name__ == "__main__":
    main()
