#!/usr/bin/env python3
"""plots.py — speedup, self-speedup and memory figures for the final experiments.

Usage (from the project folder, after parse_logs.py):
    python3 scripts/analysis/plots.py
    python3 scripts/analysis/plots.py --runs <runs.csv> --out <folder>

Reads runs.csv (from parse_logs.py) and results/final/networks.csv (for the titles
and the network order). Writes PNG and PDF files to --out:
  speedup_<Network>       speedup over sequential vs processors, Sequential at 1
  self_speedup_<Network>  T1 / TP vs processors, with the ideal line y = P
  memory_<Network>        peak memory (GB) vs processors, Sequential as a flat line
  speedup_all, self_speedup_all, memory_all   the same, one panel per network
Times are AON medians. The processor axis is log scale.
"""

import argparse
import csv
import math
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.ticker import FixedLocator, FuncFormatter, NullFormatter, NullLocator, ScalarFormatter  # noqa: E402

PROJECT = Path(__file__).resolve().parents[2]

PARALLEL = ["dijkstra", "bf", "delta"]
LABEL = {"seq": "Sequential", "dijkstra": "Parallel Dijkstra",
         "bf": "Parallel Bellman–Ford", "delta": "Parallel Δ-stepping"}
# Each version has its own color and marker, so the lines stay apart in grayscale too.
COLOR = {"dijkstra": "#257de0", "bf": "#f47230", "delta": "#00b894", "seq": "#191919"}
MARKER = {"dijkstra": "o", "bf": "s", "delta": "^"}
INK, INK_2, GRID = "#191919", "#666666", "#e6e6e6"

plt.rcParams.update({
    "font.size": 10, "axes.edgecolor": INK_2, "axes.labelcolor": INK,
    "xtick.color": INK_2, "ytick.color": INK_2, "axes.spines.top": False,
    "axes.spines.right": False, "axes.grid": True, "grid.color": GRID,
    "grid.linewidth": 0.8, "legend.frameon": False, "savefig.dpi": 200,
})


def read_csv(path):
    with open(path) as f:
        return list(csv.DictReader(f))


def title_of(net, info):
    i = info.get(net)
    if not i:
        return net
    return (f"{net} ({int(i['nodes']):,} nodes, {int(i['links']):,} links, "
            f"{int(i['zones']):,} zones)")


# {P: value} for one network and version.
def series(rows, net, version, field):
    out = {}
    for r in rows:
        if r["kind"] == "main" and r["network"] == net and r["version"] == version and r[field]:
            out[int(r["procs"])] = float(r[field])
    return dict(sorted(out.items()))


def procs_axis(ax, ps):
    ax.set_xscale("log", base=2)
    ax.xaxis.set_major_locator(FixedLocator(ps))
    ax.xaxis.set_minor_locator(NullLocator())
    ax.xaxis.set_major_formatter(ScalarFormatter())
    ax.set_xlabel("Processors (P)")


def log_y(ax):
    ax.set_yscale("log")
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:g}"))
    ax.yaxis.set_minor_formatter(NullFormatter())


def line(ax, xs, ys, version):
    ax.plot(xs, ys, color=COLOR[version], marker=MARKER[version], markersize=6,
            linewidth=2, label=LABEL[version], clip_on=False, zorder=3)


# Sequential median time divided by each parallel median time.
def plot_speedup(ax, rows, net):
    seq = series(rows, net, "seq", "median_s").get(1)
    ps = set()
    for v in PARALLEL:
        t = series(rows, net, v, "median_s")
        if seq and t:
            line(ax, list(t), [seq / x for x in t.values()], v)
            ps |= set(t)
    if not ps:
        return False
    ax.axhline(1.0, color=COLOR["seq"], linestyle="--", linewidth=1.5, label="Sequential")
    procs_axis(ax, sorted(ps))
    log_y(ax)
    ax.set_ylabel("Speedup over sequential")
    return True


# Each version's time at P = 1 divided by its time at P.
def plot_self_speedup(ax, rows, net):
    ps = set()
    for v in PARALLEL:
        t = series(rows, net, v, "median_s")
        if 1 in t:
            line(ax, list(t), [t[1] / x for x in t.values()], v)
            ps |= set(t)
    if not ps:
        return False
    ps = sorted(ps)
    ax.plot(ps, ps, color=INK_2, linestyle=":", linewidth=1.5, label="Ideal (y = P)")
    procs_axis(ax, ps)
    log_y(ax)
    ax.set_ylabel("Self-speedup (T1 / TP)")
    return True


# Peak memory of each run, with the sequential peak as a flat line.
def plot_memory(ax, rows, net):
    ps = set()
    for v in PARALLEL:
        m = series(rows, net, v, "max_rss_gb")
        if m:
            line(ax, list(m), list(m.values()), v)
            ps |= set(m)
    if not ps:
        return False
    seq = series(rows, net, "seq", "max_rss_gb").get(1)
    if seq is not None:
        ax.axhline(seq, color=COLOR["seq"], linestyle="--", linewidth=1.5, label="Sequential")
    procs_axis(ax, sorted(ps))
    ax.set_ylim(bottom=0)
    ax.set_ylabel("Peak memory (GB)")
    return True


def save(fig, out, name):
    for ext in ("png", "pdf"):
        fig.savefig(out / f"{name}.{ext}", bbox_inches="tight")
    plt.close(fig)
    print(f"wrote {out / name}.png/.pdf")


# One figure per network, then one figure with a panel per network and a shared legend.
def one_and_panels(rows, nets, info, out, name, draw):
    for net in nets:
        fig, ax = plt.subplots(figsize=(6, 4.2))
        if draw(ax, rows, net):
            ax.set_title(title_of(net, info), fontsize=10, color=INK)
            ax.legend(loc="best", fontsize=9)
            save(fig, out, f"{name}_{net}")
        else:
            plt.close(fig)
    cols = min(3, len(nets))
    nrows = math.ceil(len(nets) / cols)
    fig, axes = plt.subplots(nrows, cols, figsize=(5 * cols, 3.8 * nrows), squeeze=False)
    flat = axes.ravel()
    handles = {}
    for ax, net in zip(flat, nets):
        if draw(ax, rows, net):
            ax.set_title(title_of(net, info), fontsize=9, color=INK)
            for h, lab in zip(*ax.get_legend_handles_labels()):
                handles.setdefault(lab, h)
    for ax in flat[len(nets):]:
        ax.axis("off")
    if handles and len(flat) > len(nets):
        flat[len(nets)].legend(handles.values(), handles.keys(), loc="center", fontsize=10)
    fig.tight_layout()
    if handles and len(flat) == len(nets):
        fig.legend(handles.values(), handles.keys(), loc="upper center",
                   bbox_to_anchor=(0.5, 0.0), ncol=len(handles), fontsize=9)
    save(fig, out, f"{name}_all")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--runs", default=str(PROJECT / "results/final/runs.csv"))
    ap.add_argument("--networks", default=str(PROJECT / "results/final/networks.csv"))
    ap.add_argument("--out", default=str(PROJECT / "results/final/plots"))
    args = ap.parse_args()

    rows = read_csv(args.runs)
    info = {r["network"]: r for r in read_csv(args.networks)} if Path(args.networks).exists() else {}
    order = list(info)
    present = {r["network"] for r in rows if r["kind"] == "main"}
    nets = [n for n in order if n in present] + sorted(present - set(order))

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    one_and_panels(rows, nets, info, out, "speedup", plot_speedup)
    one_and_panels(rows, nets, info, out, "self_speedup", plot_self_speedup)
    one_and_panels(rows, nets, info, out, "memory", plot_memory)


if __name__ == "__main__":
    main()
