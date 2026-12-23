"""Replay seeds and merge coverage."""

from pathlib import Path
import subprocess
import sys

OUT = Path("build/stress")
DEFAULT_SEEDS = [*range(1, 50), 101]
# Match STRESS_PASS field order.
BIN_WIDTHS = (12, 4, 48, 16, 18, 8)
METRICS = {"line": 95, "branch": 90, "toggle": 90}


def parse_result(seed, output):
    rows = [line.split() for line in output.splitlines() if line.startswith("STRESS_PASS ")]
    if len(rows) != 1 or len(rows[0]) != 5 + len(BIN_WIDTHS):
        raise ValueError("missing, duplicate or malformed result")
    if "%Error" in output or "Assertion failed" in output:
        raise ValueError("simulation error")
    _, case, reads, writes, collisions, *fields = rows[0]
    if int(case) != seed or int(reads) != 1024 or int(writes) != 1024:
        raise ValueError("unexpected seed or transfer count")
    if not 0 < int(collisions) <= int(reads):
        raise ValueError("invalid collision count")
    masks = [int(field, 16) for field in fields]
    if any(not 0 <= mask < 1 << width for mask, width in zip(masks, BIN_WIDTHS)):
        raise ValueError("mask exceeds bin plan")
    print(*rows[0])
    return int(reads), int(writes), int(collisions), masks


def run_seed(seed):
    database = OUT / f"{seed}.dat"
    database.unlink(missing_ok=True)
    command = [
        "obj_dir/Vstress_top",
        f"+verilator+seed+{seed}",
        f"+CASE={seed}",
        f"+verilator+coverage+file+{database}",
    ]
    result = subprocess.run(
        command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=45, text=True
    )
    (OUT / f"{seed}.log").write_text(result.stdout)
    try:
        if result.returncode:
            raise ValueError(f"exit {result.returncode}")
        return database, parse_result(seed, result.stdout)
    except ValueError as error:
        sys.exit(f"{error}. Replay python3 scripts/stress.py {seed}\n{result.stdout}")


def collect_points(database, hits):
    points = {metric: set() for metric in METRICS}
    # Exclude testbench instrumentation.
    for line in database.read_text().splitlines():
        if not line.startswith("C '") or "rtl/axi_lite_peripheral.sv\x01" not in line:
            continue
        key, count = line.rsplit(" ", 1)
        # Decode Verilator's type field.
        metric = key.split("\x01t\x02")[1].split("\x01")[0]
        if metric in points:
            points[metric].add(key)
            if int(count) > 0:
                hits[metric].add(key)
    for metric in METRICS:
        if not points[metric]:
            sys.exit(f"{database} missing {metric} instrumentation")
    return points


def main(seeds):
    if len(set(seeds)) != len(seeds) or any(not 0 < seed < 2**31 for seed in seeds):
        sys.exit("Use distinct positive 31-bit seeds")
    full = len(seeds) >= len(DEFAULT_SEEDS)
    failures = []
    OUT.mkdir(parents=True, exist_ok=True)
    bins = [0] * len(BIN_WIDTHS)
    reads = writes = collisions = 0
    points = None
    hits = {metric: set() for metric in METRICS}
    for seed in seeds:
        database, fields = run_seed(seed)
        read_count, write_count, collision_count, masks = fields
        reads += read_count
        writes += write_count
        collisions += collision_count
        for index, mask in enumerate(masks):
            bins[index] |= mask
        current = collect_points(database, hits)
        if points is not None and current != points:
            sys.exit(f"Inconsistent coverage instrumentation for seed {seed}")
        points = current

    print("seeds, reads, writes, collisions:", len(seeds), reads, writes, collisions)
    for metric, observed in points.items():
        covered = len(hits[metric])
        print(metric, covered, "/", len(observed), f"{100 * covered / len(observed):.2f}%")
        if 100 * covered < METRICS[metric] * len(observed):
            failures.append(f"{metric} below {METRICS[metric]}%")
        missing = sorted(observed - hits[metric])
        (OUT / f"{metric}.miss").write_text("\n".join(missing))
    print(
        "order/resp/stall, resp/stall, policy/mask, reset/delay, collision policy/order/stall, W1C register/clear/set:",
        *[mask.bit_count() for mask in bins],
    )
    print("functional bins:", sum(mask.bit_count() for mask in bins), "/", sum(BIN_WIDTHS))
    if bins != [(1 << width) - 1 for width in BIN_WIDTHS]:
        failures.append("functional coverage hole")
    if reads + writes < 100_000:
        failures.append("under 100k checked transfers")
    if full and failures:
        sys.exit(", ".join(failures))


if __name__ == "__main__":
    main(list(map(int, sys.argv[1:])) or DEFAULT_SEEDS)
