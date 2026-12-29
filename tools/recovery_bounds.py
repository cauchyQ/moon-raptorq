"""Simultaneous one-sided failure bounds for the recorded recovery trials."""
from functools import cache
import json
import math
from verify_recovery_rates import ESI_SPACE, ROOT, table_rows, validate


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


@cache
def collision_floor(k, space=ESI_SPACE):
    """Probability of fewer than k distinct ESIs after k, k+1, k+2 draws."""
    # Track only paths with 0..2 repeats. Lost mass cannot re-enter.
    mass = [1.0, 0.0, 0.0]
    result = []
    for draws in range(k + 2):
        for repeats in range(2, -1, -1):
            unique = draws - repeats
            mass[repeats] *= 1 - max(unique, 0) / space
            if repeats:
                mass[repeats] += mass[repeats - 1] * max(unique + 1, 0) / space
        extra = draws + 1 - k
        if extra >= 0:
            result.append(max(0.0, 1 - sum(mass[:extra + 1])))
    return result


def check_collision_model():
    from itertools import product
    # Exhaust a tiny alphabet independently of the probability recurrence.
    for k in range(1, 5):
        for extra, floor in enumerate(collision_floor(k, 4)):
            draws = k + extra
            lost = sum(len(set(xs)) < k for xs in product(range(4), repeat=draws))
            if not math.isclose(floor, lost / 4**draws, abs_tol=1e-12):
                raise ValueError("collision recurrence disagrees with enumeration")


def main():
    check_collision_model()
    sizes = table_rows()
    totals = {k: [0, 0, 0, 0] for k in sizes}
    distinct = {k: [0, 0, 0] for k in sizes}
    for name, n, seed, keys in [
        ("table", 8, 1, sizes),
        ("confirmation", 32, 20261227, sizes),
        ("large", 64, 20261229, sizes[-4:]),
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
                    distinct[k][i-1] += row["distinct_failures"][i-1]
    alpha = 0.05 / (3 * len(sizes))
    print("k_prime,trials,overhead,failures,upper95,below_threshold,collision_floor,distinct_failures,distinct_upper95,distinct_below_threshold")
    for k, (n, *counts) in totals.items():
        floors = collision_floor(k)
        for i, limit in enumerate((0.01, 0.0001, 0.000001)):
            bound = upper(n, counts[i], alpha)
            distinct_bound = upper(n, distinct[k][i], alpha)
            print(f"{k},{n},{i},{counts[i]},{bound:.12g},{int(bound < limit)},{floors[i]:.12g},{distinct[k][i]},{distinct_bound:.12g},{int(distinct_bound < limit)}")


if __name__ == "__main__":
    main()
