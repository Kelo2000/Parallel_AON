#!/usr/bin/env python3
"""make_report_table.py — the report's results table for all five final networks.

Usage (from the project folder):
    python3 scripts/analysis/make_report_table.py

Reads results/final/networks.csv (network sizes), results/final/runs.csv (one row per
run configuration) and results/final/best_delta.csv (the Δ used per network). It
cross-checks the speedups against results/final/summary.csv.

One row per network, ordered by number of nodes. Speedup at P = 128 is the sequential
median AON time divided by the median AON time at P = 128. Peak memory is the maximum
resident set size in kB divided by 1024^2.

It also checks every run behind the table: the run passed its own checks (per road =
per trip, conservation), exited with status 0, and its per-road total matches the
sequential total of the same network (relative 1e-9). Any run that fails is listed.

Writes results/final/report_table.csv, report_table.md and report_table.tex, then prints
the Markdown table, the Δ values and the check result.
"""

import argparse
import csv
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
NETWORKS = ["Barcelona", "GoldCoast", "ChicagoRegional", "Philadelphia", "Sydney"]
PARALLEL = [("dijkstra", "Parallel Dijkstra"), ("delta", "Parallel Δ-stepping"),
            ("bf", "Parallel Bellman–Ford")]
TOL = 1e-9


def read_csv(path):
    with open(path) as f:
        return list(csv.DictReader(f))


def gb(kb):
    return float(kb) / 1024 ** 2


def close(a, b):
    return abs(a - b) <= TOL * max(1.0, abs(b))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--final", default=str(PROJECT / "results/final"))
    args = ap.parse_args()
    root = Path(args.final)

    info = {r["network"]: r for r in read_csv(root / "networks.csv")}
    deltas = {r["network"]: r for r in read_csv(root / "best_delta.csv")}
    summary = {(r["network"], r["version"]): r for r in read_csv(root / "summary.csv")}
    runs = {}
    for r in read_csv(root / "runs.csv"):
        if r.get("kind", "main") == "main":
            runs[(r["network"], r["version"], int(r["procs"]))] = r

    # Rows ordered by number of nodes.
    nets = sorted((n for n in NETWORKS if n in info), key=lambda n: int(info[n]["nodes"]))
    rows, problems, checked = [], [], 0
    for net in nets:
        seq = runs.get((net, "seq", 1))
        if seq is None:
            problems.append(f"{net}: no sequential run")
            continue
        t_seq = float(seq["median_s"])
        ref_total = float(seq["per_road"])

        # Check every run of this network, at every P.
        for (n, v, p), r in sorted(runs.items()):
            if n != net:
                continue
            checked += 1
            why = []
            if r["checks"] != "PASS":
                why.append("checks " + r["checks"])
            if r.get("exit_status", "0") not in ("0", ""):
                why.append("exit status " + r["exit_status"])
            if not close(float(r["per_road"]), ref_total):
                why.append(f"total {r['per_road']} differs from sequential {seq['per_road']}")
            if not close(float(r["per_road"]), float(r["per_trip"])):
                why.append("per road != per trip")
            if why:
                problems.append(f"{net} {v} P={p}: " + "; ".join(why))

        row = {
            "network": net,
            "nodes": int(info[net]["nodes"]),
            "links": int(info[net]["links"]),
            "zones": int(info[net]["zones"]),
            "trips": round(float(info[net]["total_trips"])),
            "seq_time_s": t_seq,
        }
        for v, _ in PARALLEL:
            r = runs.get((net, v, 128))
            s = t_seq / float(r["median_s"]) if r else float("nan")
            row[f"speedup_{v}_p128"] = s
            # The same number is in summary.csv; a mismatch means the inputs are out of step.
            ref = summary.get((net, v), {}).get("speedup_p128")
            if ref and abs(float(ref) - s) > 0.01:
                problems.append(f"{net} {v}: speedup {s:.3f} but summary.csv says {ref}")
        row["mem_seq_gb"] = gb(seq["max_rss_kb"])
        r = runs.get((net, "dijkstra", 128))
        row["mem_dijkstra_p128_gb"] = gb(r["max_rss_kb"]) if r else float("nan")
        row["delta"] = float(deltas[net]["delta"]) if net in deltas else float("nan")
        row["delta_factor"] = deltas[net]["factor"] if net in deltas else ""
        rows.append(row)

    # CSV with full precision.
    fields = list(rows[0].keys())
    with open(root / "report_table.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)

    # Cells as they appear in the Markdown and LaTeX tables.
    def cells(r):
        return [r["network"], f"{r['nodes']:,}", f"{r['links']:,}", f"{r['zones']:,}",
                f"{r['trips']:,}", f"{r['seq_time_s']:.2f}"] \
            + [f"{r[f'speedup_{v}_p128']:.1f}" for v, _ in PARALLEL] \
            + [f"{r['mem_seq_gb']:.2f}", f"{r['mem_dijkstra_p128_gb']:.2f}"]

    head = ["Network", "Nodes", "Links", "Zones", "Trips", "Sequential time (s)",
            "Speedup P=128: Parallel Dijkstra", "Speedup P=128: Parallel Δ-stepping",
            "Speedup P=128: Parallel Bellman–Ford",
            "Peak memory (GB): Sequential", "Peak memory (GB): Parallel Dijkstra P=128"]
    md = ["| " + " | ".join(head) + " |",
          "|" + "|".join(["---"] + ["---:"] * (len(head) - 1)) + "|"]
    md += ["| " + " | ".join(cells(r)) + " |" for r in rows]
    md_text = "\n".join(md) + "\n"
    (root / "report_table.md").write_text(md_text)

    # LaTeX table* across both columns, booktabs style, small font.
    def tex(s):
        return s.replace(",", "{,}")
    body = "\n".join("    " + " & ".join(tex(c) for c in cells(r)) + r" \\" for r in rows)
    delta_list = ", ".join(f"{r['network']} {r['delta']:.2f}" for r in rows)
    latex = rf"""\begin{{table*}}[t]
  \centering
  \small
  \caption{{Results on the five networks. Speedup is the sequential median AON time
    divided by the median AON time at $P = 128$. Peak memory is the maximum resident set
    size. $\Delta$ used: {delta_list}. (Placeholder caption: edit.)}}
  \label{{tab:results}}
  \begin{{tabular}}{{lrrrrrrrrrr}}
    \toprule
     & & & & & \multicolumn{{1}}{{c}}{{Sequential}}
     & \multicolumn{{3}}{{c}}{{Speedup at $P = 128$}}
     & \multicolumn{{2}}{{c}}{{Peak memory (GB)}} \\
    \cmidrule(lr){{7-9}} \cmidrule(lr){{10-11}}
    Network & Nodes & Links & Zones & Trips & time (s)
     & Dijkstra & $\Delta$-stepping & Bellman--Ford
     & Sequential & Dijkstra, $P = 128$ \\
    \midrule
{body}
    \bottomrule
  \end{{tabular}}
\end{{table*}}
"""
    (root / "report_table.tex").write_text(latex)

    print(md_text)
    print("Δ per network (factor x mean road time):")
    for r in rows:
        print(f"  {r['network']:16s} Δ = {r['delta']:.4f}  ({r['delta_factor']} x mean road time)")
    print(f"\nchecked {checked} runs")
    if problems:
        print("PROBLEMS:")
        for p in problems:
            print("  " + p)
    else:
        print("all runs passed: checks PASS, exit status 0, same total as sequential")
    print(f"\nwrote {root / 'report_table.csv'}, .md, .tex")


if __name__ == "__main__":
    main()
