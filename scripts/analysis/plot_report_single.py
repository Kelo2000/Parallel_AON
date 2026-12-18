#!/usr/bin/env python3
"""plot_report_single.py — the report figure for ChicagoRegional, with single-run peak memory.

Usage (from the project folder):
    python3 scripts/analysis/plot_report_single.py
    python3 scripts/analysis/plot_report_single.py --runs results/final/runs.csv --network ChicagoRegional

A copy of plot_report.py that changes only where panel (b) gets its data. Panel (a) uses the
median times in results/final/runs.csv, as before. Panel (b) uses the peak memory of the
single-run job (run_mem_single.sbatch, one AON run per configuration), read from the logs in
results/mem_single/logs with the same parser as compare_mem_single.py. This is used for all
three parallel versions and for the dashed Sequential line.
One figure with two panels side by side, 7.0 in x 2.6 in, the full width of a two-column paper.
  (a) speedup over sequential vs processors, linear y-axis starting at 0;
  (b) peak memory (GB) vs processors, log y-axis, with Sequential as a dashed line.
Speedup is the sequential median AON time divided by the parallel median AON time.
Peak memory is the maximum resident set size in kB divided by 1024^2.
Writes results/final/plots/report_fig1_single.pdf and report_fig1_single.png (300 dpi), then
prints the plotted values.
"""

import argparse
import csv
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.lines import Line2D  # noqa: E402
from matplotlib.ticker import FixedLocator, FuncFormatter, NullFormatter, NullLocator  # noqa: E402

PROJECT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from parse_logs import read_logs  # noqa: E402

# Legend and drawing order.
PARALLEL = ["dijkstra", "delta", "bf"]
LABEL = {"dijkstra": "Parallel Dijkstra", "delta": "Parallel Δ-stepping",
         "bf": "Parallel Bellman–Ford", "seq": "Sequential"}
# Each version has its own color and marker, so the lines stay apart in grayscale too.
COLOR = {"dijkstra": "#57068C", "delta": "#E69F00", "bf": "#009E73", "seq": "#7F7F7F"}
MARKER = {"dijkstra": "o", "delta": "s", "bf": "^"}
PROCS = [1, 2, 4, 8, 16, 32, 64, 128]

plt.rcParams.update({
    "font.size": 8, "axes.labelsize": 8.5, "xtick.labelsize": 8, "ytick.labelsize": 8,
    "legend.fontsize": 8.5, "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "grid.color": "#e6e6e6", "grid.linewidth": 0.6,
    "axes.linewidth": 0.6, "legend.frameon": False,
    "pdf.fonttype": 42, "ps.fonttype": 42,
})


def gb(kb):
    return float(kb) / 1024 ** 2


def load(path, network):
    """Returns the sequential row and, per parallel version, its rows sorted by P."""
    seq, par = None, {v: [] for v in PARALLEL}
    with open(path) as f:
        for r in csv.DictReader(f):
            if r["network"] != network or r.get("kind", "main") != "main":
                continue
            if r["version"] == "seq":
                seq = r
            elif r["version"] in par:
                par[r["version"]].append(r)
    if seq is None:
        raise SystemExit(f"no sequential run for {network} in {path}")
    for v in par:
        par[v].sort(key=lambda r: int(r["procs"]))
    return seq, par


def single_mem(logs, network):
    """Peak memory in GB of each single run of the network, keyed by (version, P)."""
    mem = {}
    for r in read_logs(logs):
        if r["network"] == network and r["kind"] == "main" and r["max_rss_kb"]:
            mem[(r["version"], int(r["procs"]))] = gb(r["max_rss_kb"])
    return mem


def procs_axis(ax):
    ax.set_xscale("log", base=2)
    ax.xaxis.set_major_locator(FixedLocator(PROCS))
    ax.xaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:g}"))
    ax.xaxis.set_minor_locator(NullLocator())
    ax.set_xlim(0.8, 160)
    ax.set_xlabel("Processors (P)")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--runs", default=str(PROJECT / "results/final/runs.csv"))
    ap.add_argument("--mem-logs", default=str(PROJECT / "results/mem_single/logs"))
    ap.add_argument("--network", default="ChicagoRegional")
    ap.add_argument("--out", default=str(PROJECT / "results/final/plots"))
    args = ap.parse_args()

    seq, par = load(args.runs, args.network)
    t_seq = float(seq["median_s"])
    one = single_mem(args.mem_logs, args.network)
    mem_seq = one[("seq", 1)]

    fig, (ax_a, ax_b) = plt.subplots(1, 2, figsize=(7.0, 2.6))
    rows = [("Sequential", 1, 1.0, mem_seq)]
    for v in PARALLEL:
        ps = [int(r["procs"]) for r in par[v]]
        speedup = [t_seq / float(r["median_s"]) for r in par[v]]
        mem = [one[(v, p)] for p in ps]
        style = dict(color=COLOR[v], marker=MARKER[v], markersize=4, linewidth=1.3)
        ax_a.plot(ps, speedup, **style)
        ax_b.plot(ps, mem, **style)
        rows += [(LABEL[v], p, s, m) for p, s, m in zip(ps, speedup, mem)]

    # Panel (a): speedup on a linear axis that starts at 0.
    procs_axis(ax_a)
    ax_a.set_ylim(bottom=0)
    ax_a.set_ylabel("Speedup over sequential")

    # Panel (b): peak memory on a log axis, Sequential as a flat reference line.
    ax_b.axhline(mem_seq, color=COLOR["seq"], linestyle="--", linewidth=1.2)
    procs_axis(ax_b)
    ax_b.set_yscale("log")
    # Label the axis at round values inside the data range, so every curve can be read.
    all_mem = [mem_seq] + [m for _, _, _, m in rows]
    lo, hi = min(all_mem), max(all_mem)
    ticks = [t for t in (0.1, 0.25, 0.5, 1, 2, 4, 8, 16, 32, 64) if lo / 1.3 <= t <= hi * 1.3]
    ax_b.set_ylim(lo / 1.2, hi * 1.2)
    ax_b.yaxis.set_major_locator(FixedLocator(ticks))
    ax_b.yaxis.set_minor_locator(NullLocator())
    ax_b.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:g}"))
    ax_b.yaxis.set_minor_formatter(NullFormatter())
    ax_b.set_ylabel("Peak memory (GB)")

    for ax, tag in ((ax_a, "(a)"), (ax_b, "(b)")):
        ax.text(0.02, 0.98, tag, transform=ax.transAxes, ha="left", va="top",
                fontsize=9, fontweight="bold")

    # One shared legend above both panels, in one row.
    handles = [Line2D([], [], color=COLOR[v], marker=MARKER[v], markersize=4, linewidth=1.3)
               for v in PARALLEL]
    handles.append(Line2D([], [], color=COLOR["seq"], linestyle="--", linewidth=1.2))
    fig.legend(handles, [LABEL[v] for v in PARALLEL] + [LABEL["seq"]],
               loc="upper center", ncol=4, bbox_to_anchor=(0.5, 1.0),
               handlelength=2.2, columnspacing=1.6)
    fig.tight_layout(rect=(0, 0, 1, 0.90), w_pad=2.0)

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    fig.savefig(out / "report_fig1_single.pdf", bbox_inches="tight")
    fig.savefig(out / "report_fig1_single.png", dpi=300, bbox_inches="tight")
    plt.close(fig)
    print(f"wrote {out / 'report_fig1_single.pdf'} and .png")

    print(f"\n{args.network}: sequential median {t_seq:.4f} s")
    print(f"{'version':24s} {'P':>4s} {'speedup':>9s} {'peak GB (1 run)':>16s}")
    for name, p, s, m in rows:
        print(f"{name:24s} {p:4d} {s:9.2f} {m:16.3f}")


if __name__ == "__main__":
    main()
