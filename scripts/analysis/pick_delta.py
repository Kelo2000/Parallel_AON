#!/usr/bin/env python3
"""pick_delta.py — choose the delta for Parallel Δ-stepping from the sweep logs. Never timed.

Usage (from the project folder; the sweep job calls it at its end):
    python3 scripts/analysis/pick_delta.py                          # results/final/logs/sweep -> results/final
    python3 scripts/analysis/pick_delta.py results/final/smoke/logs/sweep --out results/final/smoke

Reads every <Network>/delta_x<factor>.log in the sweep folder and writes, in --out:
  sweep.csv       the full sweep: network, factor, delta, procs, repeat, median_s, min_s, checks
  best_delta.csv  per network, the delta with the fastest median among runs whose checks
                  passed: network, factor, delta, median_s (delta exactly as it was run)
run_network.sh reads the delta from column 3 of best_delta.csv.
"""

import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from parse_logs import PROJECT, parse_log  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("sweep", nargs="?", default=str(PROJECT / "results/final/logs/sweep"))
    ap.add_argument("--out", default=str(PROJECT / "results/final"))
    args = ap.parse_args()

    rows = []
    for path in sorted(Path(args.sweep).glob("*/delta_x*.log")):
        r = parse_log(path)
        rows.append({"network": path.parent.name,
                     "factor": path.stem[len("delta_x"):],
                     "delta": r["delta"], "procs": r["procs"], "repeat": r["repeat"],
                     "median_s": r["median_s"], "min_s": r["min_s"], "checks": r["checks"]})
    if not rows:
        sys.exit(f"ERROR: no delta_x*.log files under {args.sweep}")
    rows.sort(key=lambda r: (r["network"], float(r["factor"])))

    best = []
    for net in sorted({r["network"] for r in rows}):
        ok = [r for r in rows if r["network"] == net and r["checks"] == "PASS" and r["median_s"]]
        if not ok:
            print(f"WARNING: {net}: no sweep run passed its checks; no delta chosen")
            continue
        b = min(ok, key=lambda r: float(r["median_s"]))
        best.append({"network": net, "factor": b["factor"], "delta": b["delta"],
                     "median_s": b["median_s"]})

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    with open(out / "sweep.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    with open(out / "best_delta.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["network", "factor", "delta", "median_s"])
        w.writeheader()
        w.writerows(best)

    best_of = {b["network"]: b["factor"] for b in best}
    print(f"{'network':16s} {'factor':>6s} {'delta':>14s} {'median_s':>10s}  checks")
    for r in rows:
        mark = "  <- best" if best_of.get(r["network"]) == r["factor"] else ""
        print(f"{r['network']:16s} {r['factor']:>6s} {r['delta']:>14s} "
              f"{r['median_s'] or '-':>10s}  {r['checks']}{mark}")
    print(f"wrote {out / 'sweep.csv'} and {out / 'best_delta.csv'}")


if __name__ == "__main__":
    main()
