# Parallel AON traffic assignment in MaPLe

Course project for *Programming Parallel Algorithms* (NYU, Fall 2026).

**All-or-nothing (AON) assignment:** given a road network with fixed travel times and an
origin–destination (OD) trip table, find one shortest-path tree per origin, put every OD pair's
trips on its shortest path, and add up the trips on each road. This project parallelizes that
kernel in [MaPLe](https://github.com/MPLLang/mpl).

| Version | What runs |
|---|---|
| Sequential | one origin after another, Dijkstra inside each (the baseline) |
| Parallel Dijkstra | origins in parallel, sequential Dijkstra inside each |
| Parallel Bellman–Ford | origins in parallel, parallel frontier Bellman–Ford inside each |
| Parallel Δ-stepping | origins in parallel, parallel Δ-stepping inside each |

The parallel versions add their trips into one shared flow array with atomic
compare-and-swap. After every run, two checks confirm the result: the total travel time
counted per road equals the total counted per trip, and flow is conserved at every node.

## Layout

| Folder | Contents |
|---|---|
| `src/common/` | network loader (CSR road graph and OD demand) |
| `src/seq/` | sequential AON, Dijkstra and the checks |
| `src/par/` | parallel AON and the parallel searches |
| `src/main.sml` | the program `./main` |
| `scripts/convert_tntp.py` | converts TNTP files to `data/processed/` |
| `scripts/experiments/` | the Slurm job for the final benchmark |
| `scripts/analysis/` | turns the logs into tables and plots |
| `tests/tiny/` | a small hand-solved network |
| `lib/` | mpllib (not edited) |

## How to run

**Data.** Download networks from
<https://github.com/bstabler/TransportationNetworks> into `data/raw/<Network>/`, then convert:

```bash
python3 scripts/convert_tntp.py data/raw/SiouxFalls     # writes data/processed/SiouxFalls.graph and .demand
```

`make data` converts every folder in `data/raw/`.

**Build and run.**

```bash
make main                                                       # add MPL=<path to mpl> if mpl is not on PATH
./main @mpl procs 128 -- data/processed/SiouxFalls -version dijkstra
```

```
./main @mpl procs <P> -- <prefix> [-version seq|dijkstra|bf|delta] [-delta D] [-repeat R]
```

- `-version` is `seq` (default), `dijkstra`, `bf` or `delta`. `delta` needs `-delta D`, the
  bucket width in road-time units.
- `-repeat` is the number of timed AON runs (default 5). Only the AON is timed; loading and
  the checks are not.
- The output ends with a `RESULT` line: median, min and mean time, and the checks (PASS/FAIL).

**Final experiment.** It runs on the cluster as one Slurm job. The job runs the Δ sweep, every
version on the five networks at every P, then the tables and plots, one run at a time:

```bash
python3 scripts/analysis/network_table.py      # network sizes and mean road time, needed by the job
sbatch scripts/experiments/run_final.sbatch    # or name networks: ... run_final.sbatch ChicagoRegional
```

Settings are environment variables, with these defaults:

| Variable | Default | Meaning |
|---|---|---|
| `PROCS_LIST` | `1 2 4 8 16 32 64 128` | processor counts for the parallel versions |
| `REPEAT` | `5` | timed runs per configuration |
| `REPEAT_SLOW_P1` | `3` | timed runs for Bellman–Ford and Δ-stepping at P = 1 on `SLOW_NETWORKS` |
| `SLOW_NETWORKS` | `ChicagoRegional Philadelphia Sydney` | networks where those P = 1 runs take minutes |
| `SWEEP_FACTORS` | `0.5 1 2 5 10 20` | Δ values tried, as multiples of the mean road time |
| `SWEEP_REPEAT` | `3` | timed runs per sweep point (at P = 128) |
| `SKIP_SWEEP` | `0` | `1` reuses the Δ already in `results/final/best_delta.csv` |
| `DRY_RUN` | `0` | `1` prints the commands without running anything |

Outputs go to `results/final/`: one log per run, `runs.csv`, `summary.csv`, and the plots in
`plots/` (speedup, self-speedup and peak memory). To redraw them from the logs:

```bash
python3 scripts/analysis/parse_logs.py && python3 scripts/analysis/plots.py
```

## Results

One Slurm job on one node (AMD EPYC 9754, 128 cores), five networks. Times are median AON
times over 5 runs (3 for the slowest P = 1 runs). **Speedup** = sequential time ÷ parallel time at P = 128. **Peak memory**
is the maximum resident set size of the whole process.

| Network | Nodes | Links | Zones | Trips | Sequential time (s) | Speedup P=128: Dijkstra | Δ-stepping | Bellman–Ford | Peak GB: Sequential | Dijkstra P=128 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Barcelona | 1,020 | 2,522 | 110 | 184,680 | 0.01 | 14.6 | 2.8 | 2.4 | 0.01 | 0.46 |
| GoldCoast | 4,807 | 11,140 | 1,068 | 139,256 | 0.83 | 34.0 | 9.8 | 5.7 | 0.08 | 0.84 |
| ChicagoRegional | 12,982 | 39,018 | 1,790 | 1,315,990 | 4.91 | 75.2 | 17.0 | 11.3 | 0.28 | 2.17 |
| Philadelphia | 13,389 | 40,003 | 1,525 | 14,336,062 | 4.08 | 80.2 | 15.1 | 5.9 | 0.15 | 1.70 |
| Sydney | 33,113 | 75,379 | 3,264 | 785,047 | 19.92 | 78.8 | 13.9 | 3.7 | 0.43 | 7.84 |

- **Parallel Dijkstra is the fastest:** 75–80× at P = 128 on the three large networks. It
  costs only about 1.1× the sequential time on one processor.
- **Bellman–Ford and Δ-stepping** repeat much of their work (6–23× the sequential time on one
  processor), so even at P = 128 they reach only 2.4–17×. Δ-stepping is always faster than
  Bellman–Ford.
- **Δ** is 5 × each network's mean road time, the fastest value in the sweep on every network.
- **Memory** grows with P, because up to 128 origins run at once, each with its own arrays.
  The sequential version stays under 0.5 GB.
- **Checks:** all 125 runs passed, and every version gives the same total travel time as the
  sequential version.
- Barcelona's sequential run takes only 0.014 s, so its speedups are noisy.
