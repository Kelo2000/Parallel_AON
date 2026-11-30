#!/usr/bin/env python3
"""plot.py — Milestone 7. Tables and plots from one run_experiments.sbatch job.

Usage
-----
    python3 scripts/plot.py results/timings/<date-time>
    python3 scripts/plot.py results/timings/<date-time> --drop-first

Input: the job folder written by scripts/run_experiments.sbatch:

    results/timings/<date-time>/<Network>/seq_p1.log
                                          par_p<P>.log

Each log is the normal output of ./main plus the report of /usr/bin/time -v.
Lines used:

    run 3: 0.1893s                                   one timed AON run
    per road = per trip:   PASS                      check 1
    conservation:          PASS                      check 2
    Maximum resident set size (kbytes): 812345       peak memory (whole process)

Output tables (in the job folder):

    runs.csv     network,version,procs,run,seconds           one row per run
    configs.csv  network,version,procs,runs,mean_s,std_s,max_rss_kb,
                 check_total,check_conservation              one row per log

Output plots (in results/plots/<date-time>/), one curve per network:

    speedup_vs_seq.png   mean T_seq / mean T_par(P)
    self_speedup.png     mean T_par(1) / mean T_par(P)
    runtime.png          AON time vs P (solid: par, dashed: seq)
    memory.png           maximum resident set size vs P (solid: par, dashed: seq)

Statistics: every point is the MEAN of the runs; error bars are +- one
standard deviation. For a speedup S = mean_ref / mean_P the error bar is
S * sqrt((std_ref/mean_ref)^2 + (std_P/mean_P)^2) (error of a ratio).
--drop-first leaves out run 1 (warm-up) of every log.

A network whose times are all 0 (faster than the printed resolution of
./main) cannot give a speedup; it is left out of the time plots, with a
note. It still appears in the memory plot.

Never timed. Needs matplotlib.
"""

import csv
import math
import re
import statistics
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")                     # no display needed (cluster nodes)
import matplotlib.pyplot as plt

PROJECT = Path(__file__).resolve().parent.parent

LOG_RE = re.compile(r"^(seq|par)_p(\d+)\.log$")
RUN_RE = re.compile(r"^\s*run (\d+): ([0-9.]+)s\s*$")
TOTAL_RE = re.compile(r"per road = per trip:\s+(PASS|FAIL)")
CONS_RE = re.compile(r"conservation:\s+(PASS|FAIL)")
RSS_RE = re.compile(r"Maximum resident set size \(kbytes\):\s*(\d+)")
LINKS_RE = re.compile(r"\blinks (\d+)\b")


# ---------------------------------------------------------------- helpers

def show(path):
    """Path relative to the project if possible (for printing)."""
    try:
        return path.relative_to(PROJECT)
    except ValueError:
        return path


def parse_log(path, drop_first):
    """Runs, checks, peak memory and link count of one log."""
    runs, total, cons, rss, links = [], "MISSING", "MISSING", None, None
    for line in path.read_text(errors="replace").splitlines():
        if m := RUN_RE.match(line):
            runs.append((int(m.group(1)), float(m.group(2))))
        elif m := TOTAL_RE.search(line):
            total = m.group(1)
        elif m := CONS_RE.search(line):
            cons = m.group(1)
        elif m := RSS_RE.search(line):
            rss = int(m.group(1))
        elif links is None and (m := LINKS_RE.search(line)):
            links = int(m.group(1))
    if drop_first:
        runs = [(i, t) for i, t in runs if i != 1]
    return {"runs": runs, "total": total, "cons": cons, "rss": rss, "links": links}


def mean_std(xs):
    if not xs:
        return math.nan, math.nan
    return statistics.mean(xs), (statistics.stdev(xs) if len(xs) > 1 else 0.0)


def ratio(ref, cur):
    """Speedup mean_ref/mean_cur and its error bar (error of a ratio)."""
    (m_ref, s_ref), (m_cur, s_cur) = ref, cur
    s = m_ref / m_cur
    return s, s * math.sqrt((s_ref / m_ref) ** 2 + (s_cur / m_cur) ** 2)


def usable(stat):
    """A (mean, std) we can divide by: a real, positive mean."""
    return stat is not None and not math.isnan(stat[0]) and stat[0] > 0


def find_networks(folder):
    """{network: folder with its logs}. Accepts a job folder (one subfolder
    per network) or a single network folder (logs directly inside)."""
    def has_logs(d):
        return any(LOG_RE.match(p.name) for p in d.iterdir())
    if has_logs(folder):
        return {folder.parent.name: folder}
    return {d.name: d for d in sorted(folder.iterdir()) if d.is_dir() and has_logs(d)}


def log2_axis(ax, ps):
    ax.set_xscale("log", base=2)
    ax.set_xticks(ps, [str(p) for p in ps])
    ax.set_xlabel("workers P")
    ax.grid(True, which="both", alpha=0.3)


# ---------------------------------------------------------------- main

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    drop_first = "--drop-first" in sys.argv[1:]
    if len(args) != 1:
        sys.exit("usage: python3 scripts/plot.py results/timings/<date-time> [--drop-first]")
    folder = Path(args[0]).resolve()
    if not folder.is_dir():
        sys.exit(f"ERROR: {folder} is not a folder")
    net_dirs = find_networks(folder)
    if not net_dirs:
        sys.exit(f"ERROR: no seq_p*.log / par_p*.log files in {folder} or its subfolders")

    # ---- read every log: data[network][(version, procs)] = parsed log
    data = {}
    for net, d in net_dirs.items():
        data[net] = {}
        for log in d.iterdir():
            if m := LOG_RE.match(log.name):
                data[net][(m.group(1), int(m.group(2)))] = parse_log(log, drop_first)

    # networks ordered by size (number of links), so legends read small -> large
    def size(net):
        links = [c["links"] for c in data[net].values() if c["links"] is not None]
        return links[0] if links else 0
    networks = sorted(data, key=size)
    stats = {net: {k: mean_std([t for _, t in c["runs"]]) for k, c in data[net].items()}
             for net in networks}

    # ---- runs.csv and configs.csv
    with open(folder / "runs.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["network", "version", "procs", "run", "seconds"])
        for net in networks:
            for (version, procs), c in sorted(data[net].items()):
                for i, t in c["runs"]:
                    w.writerow([net, version, procs, i, t])
    with open(folder / "configs.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["network", "version", "procs", "runs", "mean_s", "std_s",
                    "max_rss_kb", "check_total", "check_conservation"])
        for net in networks:
            for (version, procs), c in sorted(data[net].items()):
                mu, sd = stats[net][(version, procs)]
                w.writerow([net, version, procs, len(c["runs"]), mu, sd,
                            c["rss"] if c["rss"] is not None else "", c["total"], c["cons"]])

    # ---- printed summary
    print(f"\n{folder.name}{'  [run 1 dropped]' if drop_first else ''}")
    print(f"{'network':18} {'version':7} {'P':>4} {'runs':>4} {'mean s':>10} {'std s':>9} "
          f"{'max RSS MB':>11}  checks")
    for net in networks:
        for (version, procs), c in sorted(data[net].items()):
            mu, sd = stats[net][(version, procs)]
            rss = f"{c['rss'] / 1024:.1f}" if c["rss"] is not None else "-"
            print(f"{net:18} {version:7} {procs:>4} {len(c['runs']):>4} {mu:>10.4f} "
                  f"{sd:>9.4f} {rss:>11}  {c['total']}/{c['cons']}")
            if not c["runs"] or {c["total"], c["cons"]} & {"FAIL", "MISSING"}:
                print(f"   WARNING: {net} {version} procs {procs}: no runs or a failed/missing check")

    # ---- plots
    plot_dir = PROJECT / "results" / "plots" / folder.name
    plot_dir.mkdir(parents=True, exist_ok=True)
    tail = " (run 1 dropped)" if drop_first else ""
    colors = {net: f"C{i % 10}" for i, net in enumerate(networks)}
    all_p = sorted({p for net in networks for (v, p) in data[net] if v == "par"})
    written = []

    def par_ps(net):
        return sorted(p for (v, p), c in data[net].items() if v == "par" and c["runs"])

    def speedup_plot(filename, ref_key, ylabel, title):
        fig, ax = plt.subplots(figsize=(7, 5))
        ax.plot(all_p, all_p, "k--", linewidth=1, label="ideal (y = P)")
        drawn = False
        for net in networks:
            ref = stats[net].get(ref_key)
            ps = [p for p in par_ps(net) if usable(stats[net].get(("par", p)))]
            if not usable(ref) or not ps:
                print(f"   note: {net} left out of {filename} (times too small to measure, or missing)")
                continue
            s = [ratio(ref, stats[net][("par", p)]) for p in ps]
            ax.errorbar(ps, [x for x, _ in s], yerr=[e for _, e in s], marker="o",
                        capsize=3, color=colors[net], label=net)
            drawn = True
        if drawn:
            log2_axis(ax, all_p)
            ax.set_yscale("log", base=2)
            ax.set_ylabel(ylabel)
            ax.set_title(title + tail)
            ax.legend(fontsize=8)
            fig.tight_layout()
            fig.savefig(plot_dir / filename, dpi=150)
            written.append(filename)
        plt.close(fig)

    if all_p:
        speedup_plot("speedup_vs_seq.png", ("seq", 1), "speedup vs sequential (mean ± std)",
                     "AON speedup vs sequential baseline")
        speedup_plot("self_speedup.png", ("par", 1), "self-speedup (mean ± std)",
                     "AON self-speedup (parallel, P = 1 as reference)")

        # runtime.png
        fig, ax = plt.subplots(figsize=(7, 5))
        drawn = False
        for net in networks:
            ps = [p for p in par_ps(net) if usable(stats[net].get(("par", p)))]
            if not ps:
                continue
            ax.errorbar(ps, [stats[net][("par", p)][0] for p in ps],
                        yerr=[stats[net][("par", p)][1] for p in ps],
                        marker="o", capsize=3, color=colors[net], label=f"{net} par")
            if usable(stats[net].get(("seq", 1))):
                ax.axhline(stats[net][("seq", 1)][0], color=colors[net], linestyle="--",
                           linewidth=1, label=f"{net} seq")
            drawn = True
        if drawn:
            log2_axis(ax, all_p)
            ax.set_yscale("log")
            ax.set_ylabel("AON time per run, seconds (mean ± std)")
            ax.set_title("AON runtime (solid: parallel, dashed: sequential)" + tail)
            ax.legend(fontsize=7, ncol=2)
            fig.tight_layout()
            fig.savefig(plot_dir / "runtime.png", dpi=150)
            written.append("runtime.png")
        plt.close(fig)

        # memory.png
        fig, ax = plt.subplots(figsize=(7, 5))
        drawn = False
        for net in networks:
            ps = [p for p in par_ps(net) if data[net][("par", p)]["rss"] is not None]
            if not ps:
                continue
            ax.plot(ps, [data[net][("par", p)]["rss"] / 1024 for p in ps],
                    marker="o", color=colors[net], label=f"{net} par")
            seq = data[net].get(("seq", 1))
            if seq and seq["rss"] is not None:
                ax.axhline(seq["rss"] / 1024, color=colors[net], linestyle="--",
                           linewidth=1, label=f"{net} seq")
            drawn = True
        if drawn:
            log2_axis(ax, all_p)
            ax.set_yscale("log")
            ax.set_ylabel("maximum resident set size, MB (whole process)")
            ax.set_title("Peak memory (solid: parallel, dashed: sequential)" + tail)
            ax.legend(fontsize=7, ncol=2)
            fig.tight_layout()
            fig.savefig(plot_dir / "memory.png", dpi=150)
            written.append("memory.png")
        plt.close(fig)

    print(f"\nwrote {show(folder / 'runs.csv')}")
    print(f"wrote {show(folder / 'configs.csv')}")
    for name in written:
        print(f"wrote {show(plot_dir / name)}")


if __name__ == "__main__":
    main()
