#!/usr/bin/env python3
"""parse_logs.py — read the final experiment logs into CSV tables. Never timed.

Usage (from the project folder):
    python3 scripts/analysis/parse_logs.py                                   # results/final/logs -> results/final
    python3 scripts/analysis/parse_logs.py results/final/smoke/logs --out results/final/smoke

Every *.log under the logs folder is one run of ./main. From each log it reads
the RESULT line printed by the program, the /usr/bin/time -v report (peak memory, page
faults, wall time, exit status) and the host line written by the job script.

Outputs, in the --out folder:
  runs.csv     one row per log (kind is "sweep" for logs under a sweep/ folder, else "main")
  summary.csv  one row per network and version (main runs only):
               sequential time, time at P = 1, overhead at P = 1 (T1 / sequential),
               best speedup over sequential and its P, speedup and self-speedup at
               P = 128, peak memory at P = 1 and P = 128, whether every check passed
               and whether every run of the network gives the same total
  summary.md   the same table in Markdown
Times are AON medians in seconds. Standard library only.
"""

import argparse
import csv
import re
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]

LABELS = {"seq": "Sequential", "dijkstra": "Parallel Dijkstra",
          "bf": "Parallel Bellman–Ford", "delta": "Parallel Δ-stepping"}
VERSION_ORDER = ["seq", "dijkstra", "bf", "delta"]

RUN_FIELDS = ["kind", "network", "version", "label", "delta", "procs", "repeat",
              "median_s", "min_s", "mean_s", "runs", "max_rss_kb", "max_rss_gb",
              "minor_faults", "load_s", "check_s", "wall_s", "per_road", "per_trip",
              "checks", "exit_status", "host", "log"]
SUMMARY_FIELDS = ["network", "version", "label", "seq_s", "t1_s", "overhead_p1",
                  "best_speedup", "best_p", "speedup_p128", "self_speedup_p128",
                  "peak_mem_gb_p1", "peak_mem_gb_p128", "all_checks_pass", "totals_match"]

TIME_V = {
    "max_rss_kb": re.compile(r"Maximum resident set size \(kbytes\):\s*(\d+)"),
    "minor_faults": re.compile(r"Minor \(reclaiming a frame\) page faults:\s*(\d+)"),
    "wall": re.compile(r"Elapsed \(wall clock\) time \(h:mm:ss or m:ss\):\s*([\d:.]+)"),
    "exit_status": re.compile(r"Exit status:\s*(-?\d+)"),
}
HOST = re.compile(r"^#?\s*host\s+(\S+)", re.M)
NAME = re.compile(r"^(seq|dijkstra|bf|delta)_p(\d+)$")


def wall_seconds(text):
    """'1:23:12' or '7:29.23' -> seconds."""
    secs = 0.0
    for part in text.split(":"):
        secs = secs * 60 + float(part)
    return secs


def parse_log(path):
    """One log -> dict with the RUN_FIELDS (missing values are empty strings)."""
    path = Path(path)
    text = path.read_text(errors="replace")
    row = {k: "" for k in RUN_FIELDS}
    row["kind"] = "sweep" if "sweep" in path.parts else "main"
    try:
        row["log"] = str(path.resolve().relative_to(PROJECT))
    except ValueError:
        row["log"] = str(path)

    result = [line for line in text.splitlines() if line.startswith("RESULT ")]
    if result:
        for item in result[-1].split()[1:]:
            key, _, value = item.partition("=")
            if key in ("median_s", "min_s", "mean_s", "load_s", "check_s",
                       "per_road", "per_trip", "network", "version", "delta",
                       "procs", "repeat", "runs", "checks"):
                row[key] = value
    else:
        # No RESULT line (the run failed or hit the time limit): take what the file name says.
        row["network"] = path.parent.name
        m = NAME.match(path.stem)
        if m:
            row["version"], row["procs"] = m.group(1), m.group(2)
        row["checks"] = "NO_RESULT"

    for key, rx in TIME_V.items():
        m = rx.search(text)
        if m:
            if key == "wall":
                row["wall_s"] = f"{wall_seconds(m.group(1)):.2f}"
            else:
                row[key] = m.group(1)
    if row["max_rss_kb"]:
        row["max_rss_gb"] = f"{int(row['max_rss_kb']) / 1024 ** 2:.4f}"
    m = HOST.search(text)
    if m:
        row["host"] = m.group(1)
    row["label"] = LABELS.get(row["version"], row["version"])
    return row


def read_logs(folder):
    rows = [parse_log(p) for p in sorted(Path(folder).rglob("*.log"))]
    return rows


def num(x):
    return float(x) if x not in ("", None) else None


def summarize(rows):
    main = [r for r in rows if r["kind"] == "main" and r["median_s"]]
    networks = []
    for r in main:
        if r["network"] not in networks:
            networks.append(r["network"])
    out = []
    for net in networks:
        mine = [r for r in main if r["network"] == net]
        seq = [r for r in mine if r["version"] == "seq"]
        seq_s = num(seq[0]["median_s"]) if seq else None
        totals = [num(r["per_road"]) for r in mine if r["per_road"]]
        ref = totals[0] if totals else None
        totals_match = all(abs(t - ref) <= 1e-9 * max(1.0, abs(ref)) for t in totals)
        for version in VERSION_ORDER:
            runs = {int(r["procs"]): r for r in mine if r["version"] == version}
            if not runs:
                continue
            t = {p: num(r["median_s"]) for p, r in runs.items()}
            mem = {p: num(r["max_rss_gb"]) for p, r in runs.items()}
            s = {k: "" for k in SUMMARY_FIELDS}
            s.update(network=net, version=version, label=LABELS[version],
                     all_checks_pass=all(r["checks"] == "PASS" for r in runs.values()),
                     totals_match=totals_match)
            if seq_s is not None:
                s["seq_s"] = f"{seq_s:.6f}"
            if 1 in t:
                s["t1_s"] = f"{t[1]:.6f}"
                if seq_s:
                    s["overhead_p1"] = f"{t[1] / seq_s:.3f}"
            if seq_s:
                best_p = min(t, key=lambda p: t[p])
                s["best_speedup"] = f"{seq_s / t[best_p]:.3f}"
                s["best_p"] = best_p
                if 128 in t:
                    s["speedup_p128"] = f"{seq_s / t[128]:.3f}"
            if 1 in t and 128 in t:
                s["self_speedup_p128"] = f"{t[1] / t[128]:.3f}"
            if mem.get(1) is not None:
                s["peak_mem_gb_p1"] = f"{mem[1]:.3f}"
            if mem.get(128) is not None:
                s["peak_mem_gb_p128"] = f"{mem[128]:.3f}"
            out.append(s)
    return out


def write_csv(path, fields, rows):
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)


def markdown(summary):
    head = ["Network", "Version", "Sequential (s)", "T1 (s)", "T1 / seq", "Best speedup",
            "at P", "Speedup P=128", "Self-speedup P=128", "Peak mem P=1 (GB)",
            "Peak mem P=128 (GB)", "Checks", "Totals match"]
    keys = ["network", "label", "seq_s", "t1_s", "overhead_p1", "best_speedup", "best_p",
            "speedup_p128", "self_speedup_p128", "peak_mem_gb_p1", "peak_mem_gb_p128",
            "all_checks_pass", "totals_match"]
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for s in summary:
        cells = []
        for k in keys:
            v = s[k]
            if isinstance(v, bool):
                v = "PASS" if v else "FAIL"
            cells.append(str(v) if v != "" else "—")
        lines.append("| " + " | ".join(cells) + " |")
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("logs", nargs="?", default=str(PROJECT / "results/final/logs"))
    ap.add_argument("--out", default=str(PROJECT / "results/final"))
    args = ap.parse_args()

    rows = read_logs(args.logs)
    if not rows:
        sys.exit(f"ERROR: no .log files under {args.logs}")
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    write_csv(out / "runs.csv", RUN_FIELDS, rows)
    summary = summarize(rows)
    write_csv(out / "summary.csv", SUMMARY_FIELDS, summary)
    (out / "summary.md").write_text(markdown(summary))

    bad = [r for r in rows if r["checks"] != "PASS" or r["exit_status"] not in ("0", "")]
    print(markdown(summary))
    print(f"{len(rows)} logs read; wrote runs.csv, summary.csv, summary.md in {out}")
    for r in bad:
        print(f"WARNING: {r['log']}: checks {r['checks']}, exit status {r['exit_status'] or '?'}")


if __name__ == "__main__":
    main()
