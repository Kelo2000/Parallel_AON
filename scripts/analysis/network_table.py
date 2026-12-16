#!/usr/bin/env python3
"""network_table.py — summary table of the networks used in the final experiments.

Usage (from the project folder):
    python3 scripts/analysis/network_table.py                    # the five final networks
    python3 scripts/analysis/network_table.py SiouxFalls Braess  # any processed networks

Reads data/processed/<Name>.graph and .demand and writes
results/final/networks.csv and results/final/networks.md with one row per network:
network, zones, nodes, links, OD pairs, total trips, zero-time roads, mean road time,
first_thru (0-based). The mean road time is the sum of road times divided by the number
of roads; the delta sweep uses it as its unit. Standard library only, never timed.
"""

import csv
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
PROCESSED = PROJECT / "data" / "processed"
OUT = PROJECT / "results" / "final"
NETWORKS = ["Barcelona", "GoldCoast", "ChicagoRegional", "Philadelphia", "Sydney"]
FIELDS = ["network", "zones", "nodes", "links", "od_pairs", "total_trips",
          "zero_time_roads", "mean_road_time", "first_thru"]


def summarize(name):
    with open(PROCESSED / f"{name}.graph") as f:
        if f.readline().split() != ["AON_GRAPH"]:
            sys.exit(f"ERROR: {name}.graph does not start with AON_GRAPH")
        n, m, z, first_thru = map(int, f.readline().split())
        times = [float(line.split()[2]) for line in f if line.strip()]
    if len(times) != m:
        sys.exit(f"ERROR: {name}.graph header says {m} links, found {len(times)}")
    with open(PROCESSED / f"{name}.demand") as f:
        if f.readline().split() != ["AON_DEMAND"]:
            sys.exit(f"ERROR: {name}.demand does not start with AON_DEMAND")
        _, p = map(int, f.readline().split())
        trips = [float(line.split()[2]) for line in f if line.strip()]
    if len(trips) != p:
        sys.exit(f"ERROR: {name}.demand header says {p} pairs, found {len(trips)}")
    return {"network": name, "zones": z, "nodes": n, "links": m, "od_pairs": p,
            "total_trips": round(sum(trips), 4),
            "zero_time_roads": sum(1 for t in times if t == 0.0),
            "mean_road_time": sum(times) / m, "first_thru": first_thru}


def main():
    names = sys.argv[1:] or NETWORKS
    rows = [summarize(n) for n in names]
    OUT.mkdir(parents=True, exist_ok=True)
    with open(OUT / "networks.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        for r in rows:
            w.writerow({**r, "mean_road_time": repr(r["mean_road_time"])})
    head = ["Network", "Zones", "Nodes", "Links", "OD pairs", "Total trips",
            "Zero-time roads", "Mean road time", "first_thru (0-based)"]
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for r in rows:
        lines.append(f"| {r['network']} | {r['zones']:,} | {r['nodes']:,} | {r['links']:,} | "
                     f"{r['od_pairs']:,} | {r['total_trips']:,.2f} | {r['zero_time_roads']:,} | "
                     f"{r['mean_road_time']:.4f} | {r['first_thru']:,} |")
    (OUT / "networks.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    print(f"wrote {(OUT / 'networks.csv').relative_to(PROJECT)} and "
          f"{(OUT / 'networks.md').relative_to(PROJECT)}")


if __name__ == "__main__":
    main()
