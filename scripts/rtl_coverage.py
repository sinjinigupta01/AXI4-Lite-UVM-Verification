#!/usr/bin/env python3
"""Merge DUT-only Verilator coverage."""
import argparse
import json
from pathlib import Path

METRICS = ("line", "branch", "expr", "toggle")
MINIMUM = {"line": 100, "branch": 100, "expr": 100, "toggle": 99.4}
CONSTANT_TOGGLES = {
    f"{signal}[0]:{transition}"
    for signal in ("bresp", "rresp")
    for transition in ("0->1", "1->0")
}
TARGET = "rtl/axi_lite_regs.sv"


def read_database(path):
    points = {}
    for line in path.read_text().splitlines():
        if not line.startswith("C '"):
            continue
        key, count = line.rsplit(" ", 1)
        fields = dict(
            part.split("\x02", 1)
            for part in key[3:-1].split("\x01")
            if "\x02" in part
        )
        filename = fields.get("f", "").replace("\\", "/")
        if filename != TARGET and not filename.endswith("/" + TARGET):
            continue
        metric = fields.get("t", "")
        if metric == "expression":
            metric = "expr"
        if metric not in METRICS:
            continue
        count = int(count)
        if count < 0 or key in points:
            raise ValueError(f"{path}: invalid coverage point")
        points[key] = (metric, count, fields)
    for metric in METRICS:
        if not any(point[0] == metric for point in points.values()):
            raise ValueError(f"{path}: missing {metric} instrumentation")
    return points


def merge(paths):
    # Require identical instrumentation.
    if not paths or len(set(paths)) != len(paths):
        raise ValueError("Supply distinct coverage databases")
    merged = read_database(paths[0])
    for path in paths[1:]:
        points = read_database(path)
        if points.keys() != merged.keys():
            raise ValueError(f"{path}: coverage point set changed")
        for key, (metric, count, fields) in points.items():
            merged[key] = (metric, merged[key][1] + count, fields)
    report = {}
    for metric in METRICS:
        entries = sorted((key, fields, count) for key, (kind, count, fields) in merged.items()
                         if kind == metric)
        missing = [
            {"file": fields.get("f"), "line": fields.get("l"), "column": fields.get("n"),
             "point": fields.get("o"), "hierarchy": fields.get("h")}
            for _, fields, count in entries if count == 0
        ]
        total = len(entries)
        hits = total - len(missing)
        report[metric] = {"hit": hits, "total": total, "percent": round(100 * hits / total, 2),
                          "minimum": MINIMUM[metric], "uncovered": missing}
    return report


def gate_failures(report):
    failures = []
    for metric, data in report.items():
        if 100 * data["hit"] < data["minimum"] * data["total"]:
            failures.append(f"{metric} below {data['minimum']}%")
        if metric == "toggle":
            # Keep constant points visible.
            unexpected = [point for point in data["uncovered"]
                          if point["point"] not in CONSTANT_TOGGLES]
            if unexpected:
                failures.append(f"{len(unexpected)} unexpected uncovered toggle points")
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--enforce", action="store_true")
    parser.add_argument("databases", type=Path, nargs="+")
    args = parser.parse_args()
    try:
        report = merge(args.databases)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"Coverage report failed: {exc}\n")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    payload = {"rtl": TARGET, "databases": [str(path) for path in args.databases],
               "thresholds_enforced": args.enforce, "metrics": report}
    args.output.write_text(json.dumps(payload, indent=2) + "\n")
    for metric, data in report.items():
        print(f"RTL_COVERAGE {metric}: {data['hit']}/{data['total']} ({data['percent']:.2f}%)")
        for point in data["uncovered"]:
            print(f"  MISS {metric} {point['file']}:{point['line']} {point['point']} {point['hierarchy']}")
    failures = gate_failures(report)
    if args.enforce and failures:
        parser.exit(1, f"RTL coverage below target: {', '.join(failures)}\n")


if __name__ == "__main__":
    main()
