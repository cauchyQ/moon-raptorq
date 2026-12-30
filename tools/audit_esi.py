"""Outward-rounded occupancy bounds for independent uniform ESI sampling."""
from itertools import product
from verify_recovery_rates import ESI_SPACE, ROOT, table_rows

SCALE = 10**60


def bounds(sizes, space):
    # State r means exactly r repeated draws. States above two cannot return.
    lower = [SCALE, 0, 0]
    upper = lower.copy()
    result = {}
    for d in range(max(sizes) + 2):
        for mass, bias in ((lower, 0), (upper, space - 1)):
            for r in range(min(2, d + 1), -1, -1):
                keep = mass[r] * (space - max(0, d - r))
                enter = mass[r-1] * (d - r + 1) if r else 0
                mass[r] = (keep + enter + bias) // space
        for extra in range(3):
            k = d + 1 - extra
            if k in sizes:
                lo = max(0, SCALE - sum(upper[:extra+1]))
                hi = min(SCALE, SCALE - sum(lower[:extra+1]))
                assert 0 <= lo <= hi <= SCALE
                result[k, extra] = lo, hi
    return result


def audit():
    for space in (3, 4, 5):
        for (k, extra), (lo, hi) in bounds(set(range(1, space+1)), space).items():
            count = sum(len(set(xs)) < k for xs in product(range(space), repeat=k+extra))
            total = space**(k+extra)
            assert lo*total <= count*SCALE <= hi*total
    sizes = table_rows()
    rows = bounds(set(sizes), ESI_SPACE)
    assert len(rows) == 1431
    lines = ["k_prime,extra,lower_scaled,upper_scaled,scale,limit_denominator,exceeds"]
    for extra, denominator in enumerate((100, 10000, 1000000)):
        violations = []
        for k in sizes:
            lo, hi = rows[k, extra]
            exceeds = lo*denominator > SCALE
            assert exceeds or hi*denominator <= SCALE
            if exceeds:
                violations.append(k)
            lines.append(f"{k},{extra},{lo},{hi},{SCALE},{denominator},{int(exceeds)}")
        print(extra, len(violations), min(violations))
    return "\n".join(lines)+"\n"


if __name__ == "__main__":
    import sys
    report = ROOT / "reports" / "esi-bounds.csv"
    data = audit()
    if sys.argv[1:] == ["--write"]:
        report.write_text(data, encoding="ascii")
    elif report.read_text(encoding="ascii") != data:
        raise SystemExit("ESI bounds differ from checked report")
