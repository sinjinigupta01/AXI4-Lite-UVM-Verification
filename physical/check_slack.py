import json
import math
import sys
from pathlib import Path

MAX_PATHS = 10000
TOLERANCE = 0.0001


def read_paths(report):
    # Read endpoint and slack
    paths = []
    endpoint = None
    for line in report.read_text().splitlines():
        fields = line.split()
        if line.startswith("Endpoint:"):
            if endpoint is not None:
                sys.exit(f"Incomplete path in {report}")
            endpoint = fields[1]
        elif len(fields) == 3 and fields[1] == "slack" and fields[2] in ("(MET)", "(VIOLATED)"):
            if endpoint is None:
                sys.exit(f"Missing endpoint in {report}")
            slack = float(fields[0])
            if not math.isfinite(slack):
                sys.exit(f"Nonfinite slack in {report}")
            paths.append((slack, endpoint))
            endpoint = None

    if endpoint is not None or not paths or len(paths) >= MAX_PATHS:
        sys.exit(f"Empty or truncated report: {report}")
    return sorted(paths)


def check_margin(folder, kind, test, other, change):
    # Compare the same endpoints
    results = {}
    for case in ("clean", "setup_bug", "hold_bug", "restored"):
        paths = read_paths(folder / f"{case}_{kind}.rpt")
        results[case] = paths
        negative = sum(slack < 0 for slack, name in paths)
        print(case, kind, "paths", len(paths), "worst", paths[0],
              "largest reported", paths[-1], "negative", negative)

    clean = results["clean"]
    if clean != results["restored"] or clean != results[other]:
        sys.exit(f"Unintended change to {kind}")

    # Check worst slack
    original = clean[0][0]
    changed = results[test][0][0]
    if original < 0 or changed >= 0 or abs(original - changed - change) > TOLERANCE:
        sys.exit(f"Unexpected {kind} margin")
    return {
        "reported_paths": len(clean),
        "worst_endpoint": clean[0][1],
        "worst_slack_ns": original,
        "negative_paths": sum(slack < 0 for slack, _ in clean),
        "negative_control_ns": changed,
        "restored_slack_ns": results["restored"][0][0],
    }


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    summary = {
        "setup": check_margin(folder, "max", "setup_bug", "hold_bug", 4.0),
        "hold": check_margin(folder, "min", "hold_bug", "setup_bug", 0.05),
    }
    (folder / "timing.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary))
    print("SLACK_LAB_PASS")
