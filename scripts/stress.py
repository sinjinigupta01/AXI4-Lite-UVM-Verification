"""Replay seeds and merge coverage."""

from pathlib import Path
import subprocess
import sys

OUT = Path("build/stress")
DEFAULT_SEEDS = [*range(1, 50), 101]
# Match STRESS_PASS field order.
BIN_WIDTHS = (12, 4, 48, 16)
METRICS = ("line", "branch", "toggle")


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
    rows = [line.split() for line in result.stdout.splitlines() if line.startswith("STRESS_PASS ")]
    if result.returncode or len(rows) != 1 or int(rows[0][1]) != seed:
        sys.exit(f"Replay python3 scripts/stress.py {seed}\n{result.stdout}")
    print(*rows[0])
    return database, rows[0][2:]


def collect_points(database, points, hits):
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


def main(seeds):
    OUT.mkdir(parents=True, exist_ok=True)
    bins = [0] * len(BIN_WIDTHS)
    reads = writes = collisions = 0
    points = {metric: set() for metric in METRICS}
    hits = {metric: set() for metric in METRICS}
    for seed in seeds:
        database, fields = run_seed(seed)
        read_count, write_count, collision_count, *masks = fields
        reads += int(read_count)
        writes += int(write_count)
        collisions += int(collision_count)
        for index, mask in enumerate(masks):
            bins[index] |= int(mask, 16)
        collect_points(database, points, hits)

    print("seeds, reads, writes, collisions:", len(seeds), reads, writes, collisions)
    for metric, observed in points.items():
        if not observed:
            sys.exit(f"No {metric} instrumentation found")
        covered = len(hits[metric])
        print(metric, covered, "/", len(observed), f"{100 * covered / len(observed):.2f}%")
        missing = sorted(observed - hits[metric])
        (OUT / f"{metric}.miss").write_text("\n".join(missing))
    print(
        "order/resp/stall, resp/stall, policy/mask, reset/delay:",
        *[mask.bit_count() for mask in bins],
    )
    # Allow partial seed replays.
    if len(seeds) >= len(DEFAULT_SEEDS) and bins != [(1 << width) - 1 for width in BIN_WIDTHS]:
        sys.exit("functional coverage hole")


if __name__ == "__main__":
    main(list(map(int, sys.argv[1:])) or DEFAULT_SEEDS)
