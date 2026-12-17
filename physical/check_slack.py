"""Verify timing recovery after perturbation."""

from pathlib import Path
import re
import sys

folder = Path(sys.argv[1])
data = {}
for case in ("clean", "setup_bug", "hold_bug", "restored"):
    for kind in ("max", "min"):
        text = (folder / f"{case}_{kind}.rpt").read_text()
        paths = []
        for block in text.split("Startpoint: ")[1:]:
            match = re.search(r"(-?\d+\.\d+)\s+slack \((?:MET|VIOLATED)\)", block)
            if match:
                endpoint = block.split("Endpoint: ")[1].split()[0]
                paths.append((float(match[1]), endpoint))
        if not 0 < len(paths) < 10000:
            sys.exit("empty or truncated timing report")
        paths.sort()
        data[case, kind] = paths
        print(
            case,
            kind,
            "paths",
            len(paths),
            "worst",
            paths[0],
            "largest reported",
            paths[-1],
            "negative",
            sum(slack < 0 for slack, _ in paths),
        )
# Check both timing directions.
for kind, bug, other, delta in [
    ("max", "setup_bug", "hold_bug", 4),
    ("min", "hold_bug", "setup_bug", 0.05),
]:
    clean = data["clean", kind]
    bad = data[bug, kind][0][0]
    if clean != data["restored", kind] or clean != data[other, kind]:
        sys.exit(f"unintended change to {kind}")
    if clean[0][0] < 0 or bad >= 0 or abs(clean[0][0] - bad - delta) > 0.0001:
        sys.exit(f"unexpected {kind} margin")
print("SLACK_LAB_PASS")
