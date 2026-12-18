#!/usr/bin/env python3
"""compare_mem_single.py — compare the peak memory of single-run jobs with the final experiments. Never timed.

Usage (from the project folder):
    python3 scripts/analysis/compare_mem_single.py

It reads the logs of run_mem_single.sbatch (results/mem_single/logs, one AON run per
configuration) with the same parser as parse_logs.py, and the peak memory of the same
configurations from results/final/runs.csv (5 AON runs, or 3 for Bellman–Ford and
Δ-stepping at P = 1 on the three large networks). Peak memory is the maximum resident set
size from /usr/bin/time -v, in GB (kB / 1024^2).

Outputs, in results/mem_single:
  compare.csv  one row per network, version and P: runs in the final experiments, peak GB
               there, peak GB with one run, the difference (one run minus final), the ratio
               (one run / final), lower_10pct (the single run is more than 10% lower), and
               whether the single run passed every check
  compare.md   the same table in Markdown, with flagged rows marked
It also prints the Markdown table. Standard library only.
"""
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from parse_logs import read_logs, LABELS  # noqa: E402

PROJECT = Path(__file__).resolve().parents[2]
FINAL_RUNS = PROJECT / "results/final/runs.csv"
SINGLE_LOGS = PROJECT / "results/mem_single/logs"
OUT = PROJECT / "results/mem_single"
NETWORKS = ["Barcelona", "GoldCoast", "ChicagoRegional", "Philadelphia", "Sydney"]
VERSIONS = ["seq", "dijkstra", "delta", "bf"]
FIELDS = ["network", "version", "label", "procs", "final_runs", "peak_gb_final",
          "peak_gb_single", "diff_gb", "ratio", "lower_10pct", "single_ok"]


# A single run is OK if it passed the checks, exited with 0, and its per-road and per-trip
# totals agree with each other and with the final experiments.
def single_ok(row, final):
    return (row["checks"] == "PASS" and row["exit_status"] == "0"
            and row["per_road"] != "" and row["per_road"] == row["per_trip"]
            and row["per_road"] == final["per_road"] and row["repeat"] == "1")


def main():
    with open(FINAL_RUNS, newline="") as f:
        final = {(r["network"], r["version"], int(r["procs"])): r
                 for r in csv.DictReader(f) if r["kind"] == "main"}
    single = {(r["network"], r["version"], int(r["procs"])): r
              for r in read_logs(SINGLE_LOGS) if r["kind"] == "main"}

    rows, missing = [], []
    for key in sorted(final, key=lambda k: (NETWORKS.index(k[0]), VERSIONS.index(k[1]), k[2])):
        if key not in single or not single[key]["max_rss_gb"]:
            missing.append(key)
            continue
        fin, one = final[key], single[key]
        gb_fin, gb_one = float(fin["max_rss_gb"]), float(one["max_rss_gb"])
        ratio = gb_one / gb_fin
        rows.append({
            "network": key[0], "version": key[1], "label": LABELS.get(key[1], key[1]),
            "procs": key[2], "final_runs": fin["repeat"],
            "peak_gb_final": f"{gb_fin:.3f}", "peak_gb_single": f"{gb_one:.3f}",
            "diff_gb": f"{gb_one - gb_fin:+.3f}", "ratio": f"{ratio:.3f}",
            "lower_10pct": ratio < 0.9, "single_ok": single_ok(one, fin),
        })

    OUT.mkdir(parents=True, exist_ok=True)
    with open(OUT / "compare.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        w.writerows(rows)

    lines = ["| Network | Version | P | Runs (final) | Peak GB (final) | Peak GB (1 run) "
             "| Diff GB | Ratio | > 10% lower | Checks OK |",
             "|---|---|---:|---:|---:|---:|---:|---:|:---:|:---:|"]
    for r in rows:
        mark = "**yes**" if r["lower_10pct"] else ""
        lines.append(f"| {r['network']} | {r['label']} | {r['procs']} | {r['final_runs']} "
                     f"| {r['peak_gb_final']} | {r['peak_gb_single']} | {r['diff_gb']} "
                     f"| {r['ratio']} | {mark} | {'yes' if r['single_ok'] else 'NO'} |")
    text = "\n".join(lines) + "\n"
    (OUT / "compare.md").write_text(text)
    print(text)

    flagged = sum(r["lower_10pct"] for r in rows)
    bad = [r for r in rows if not r["single_ok"]]
    print(f"{len(rows)} configurations compared, {flagged} more than 10% lower with one run, "
          f"{len(bad)} single runs not OK, {len(missing)} missing.")
    for key in missing:
        print("missing single run:", *key)


if __name__ == "__main__":
    main()
