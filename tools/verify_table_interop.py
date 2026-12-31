"""Cross-check exactly one loss profile at each RFC 6330 table row."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import subprocess

from reference_oracle import raptorq
from verify_recovery_rates import table_rows


def verify(task):
    k, binary = task
    source = bytes((i * 17 + 11) % 256 for i in range(k))
    count = (k + 9) // 10 + 16
    ref = raptorq.Encoder.with_defaults(source, 1)
    repairs = {}
    for encoded in ref.get_encoded_packets(count):
        packet = bytes(encoded)
        if len(packet) != 5 or packet[0] != 0:
            raise ValueError(f"unexpected symbol shape at K={k}")
        esi = int.from_bytes(packet[1:4], "big")
        if esi >= k:
            repairs[esi] = packet[4]
    expected = bytes(repairs[i] for i in range(k, k + count))
    env = dict(os.environ)
    env.pop("RAPTORQ_RECOVERY_K", None)
    env["RAPTORQ_STANDARD_K"] = str(k)
    env["RAPTORQ_FEEDBACK_CHECK"] = "1"
    env[f"RAPTORQ_RUST_{k}"] = expected.hex()
    case = json.loads(subprocess.check_output([binary], env=env))
    actual = bytes.fromhex(case["repairs_hex"])
    if case["k"] != k or not case["recovered"] or actual != expected:
        raise ValueError(f"Rust to MoonBit mismatch at K={k}")
    decoder = raptorq.Decoder.with_defaults(k, 1)
    recovered = None
    for i, value in enumerate(source):
        if i % 10:
            recovered = decoder.decode(i.to_bytes(4, "big") + bytes([value])) or recovered
    for i, value in enumerate(actual, k):
        recovered = decoder.decode(i.to_bytes(4, "big") + bytes([value])) or recovered
    if recovered is None or bytes(recovered) != source:
        raise ValueError(f"MoonBit to Rust mismatch at K={k}")
    return dict(k=k, repairs=count, sha256=hashlib.sha256(actual).hexdigest(),
                rust_to_moonbit=True, moonbit_to_rust=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--workers", type=int, default=2)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    sizes = table_rows()
    tasks = [(k, str(args.binary.resolve())) for k in sizes]
    with ProcessPoolExecutor(max_workers=args.workers) as pool, args.output.open("x") as stream:
        total = 0
        for row in pool.map(verify, tasks):
            print(json.dumps(row, separators=(",", ":")), file=stream, flush=True)
            total += row["repairs"]
    print(f"{len(sizes)} duplicate arrival and rank-checked feedback cases passed")
    print(f"{len(sizes)} bidirectional cases, {total} matching repair octets")


if __name__ == "__main__":
    main()
