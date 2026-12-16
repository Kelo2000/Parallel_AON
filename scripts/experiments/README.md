# scripts/experiments — final experiments

This folder holds the final benchmark: one Slurm job, `run_final.sbatch`, and the shell
scripts it calls. They run the project program `./main` (built from `main.mlb` with
`make main`). The Python scripts that
turn the logs into tables and plots are in `scripts/analysis/`. All outputs go to
`results/final/`.

## What is run

**Networks:** Barcelona, GoldCoast, ChicagoRegional, Philadelphia, Sydney.

| Plot label | `-version` | What runs |
|---|---|---|
| Sequential | `seq` | `AonSeq.aon` (one reused workspace), P = 1 only |
| Parallel Dijkstra | `dijkstra` | `AonPar.aon_par (g, d, AonSeq.dijkstra)` |
| Parallel Bellman–Ford | `bf` | `AonPar.aon_par (g, d, FrontierBFSinglePass.bf_search)` |
| Parallel Δ-stepping | `delta` | `AonPar.aon_par (g, d, DeltaStepping.delta_search D)`, D from the sweep |

- All versions load trips with the tree walk (`load_tree` / `load_tree_par`).
- The parallel versions run at P = 1, 2, 4, 8, 16, 32, 64, 128.
- Each configuration gets 5 timed AON runs, and the median is reported. Bellman–Ford and
  Δ-stepping at P = 1 on ChicagoRegional, Philadelphia and Sydney get 3. These numbers are
  the `REPEAT`, `REPEAT_SLOW_P1` and `SLOW_NETWORKS` variables at the top of `run_network.sh`.
- **Checks after every run** (never timed):
  - per-road total travel time (`AonSeq.total_travel_time`);
  - per-trip total (`AonSeq.total_trip_time`, one reused workspace, so the checks do not
    raise peak memory);
  - flow conservation (`AonSeq.conservation_error`).
- Only the AON call is timed. Loading and checks are timed for information only.
- **Δ for each network:** the sweep job runs Parallel Δ-stepping at P = 128 (3 repeats) with
  Δ = 0.5, 1, 2, 5, 10 and 20 × the network's mean road time, and picks the fastest median.
- **No overlap:** the job runs every configuration one after another. It asks for 128 CPUs
  with no node type, so Slurm may place it on any type (the final results ran on bn043,
  AMD EPYC 9754).
- At the start of each job, the host, CPU model, core count and date are written to
  `results/final/logs/<Network>/machine_<job id>.txt`.

## Files

| File | What it is |
|---|---|
| `run_final.sbatch` | **the whole experiment as one job**: sweep, networks, tables, plots |
| `sweep_delta.sh` | the Δ sweep; ends by calling `pick_delta.py` |
| `run_network.sh` | all runs for one network |
| `common.sh` | shell helpers (`run_one`, machine record, delta lookup) |
| `../analysis/network_table.py` | writes `results/final/networks.csv` and `networks.md` |
| `../analysis/pick_delta.py` | writes `results/final/sweep.csv` and `best_delta.csv` |
| `../analysis/parse_logs.py` | logs → `results/final/runs.csv`, `summary.csv`, `summary.md` |
| `../analysis/plots.py` | `runs.csv` → speedup, self-speedup and memory figures in `results/final/plots/` |

## Program usage and output

```
./main @mpl procs <P> -- <prefix> [-version seq|dijkstra|bf|delta] [-delta D] [-repeat R]
```

The output shows the load time, each run time, then median, min and mean, then the
checks. The last line is machine-readable, for example:

```
RESULT network=Barcelona version=delta delta=1.290693042 procs=1 repeat=1 median_s=0.158247 min_s=0.158247 mean_s=0.158247 runs=0.158247 load_s=2.3816 check_s=0.0153 per_road=1228680.0756 per_trip=1228680.0756 checks=PASS
```

`delta=-` for versions other than `delta`. `checks=PASS` means per road = per trip
(relative 1e-9) and conservation both passed.

## Expected duration

About 5.3 h in all (sweep ~10 min, Barcelona ~2 min, GoldCoast ~40 min, ChicagoRegional
~66 min, Philadelphia ~45 min, Sydney ~2.5 h); the actual final job took 4 h 21 min. The time
limit is 12 h.

## Commands

```bash
# Build the program (from the project folder; add MPL=../bin/mpl if mpl is not on PATH)
make main

# Network table (needed by the jobs for the mean road time)
python3 scripts/analysis/network_table.py

# Submit the whole experiment (sweep, five networks, then tables and plots), one run at a time
sbatch scripts/experiments/run_final.sbatch
DRY_RUN=1 bash scripts/experiments/run_final.sbatch       # print every command without running anything
SKIP_SWEEP=1 sbatch scripts/experiments/run_final.sbatch  # rerun the networks with the existing best_delta.csv
sbatch scripts/experiments/run_final.sbatch Sydney        # sweep + only the networks named

# After the jobs: tables, then plots
python3 scripts/analysis/pick_delta.py                 # already run by the sweep job; rerun if needed
python3 scripts/analysis/parse_logs.py                 # results/final/runs.csv, summary.csv, summary.md
python3 scripts/analysis/plots.py                      # results/final/plots/

# Local tests on a small network (not measurements; outputs go to results/final/smoke/)
NETWORKS=Barcelona PROCS=1 REPEAT=1 OUT_ROOT=results/final/smoke bash scripts/experiments/sweep_delta.sh
PROCS_LIST="1 2" REPEAT=1 OUT_ROOT=results/final/smoke bash scripts/experiments/run_network.sh Barcelona
python3 scripts/analysis/parse_logs.py results/final/smoke/logs --out results/final/smoke
python3 scripts/analysis/plots.py --runs results/final/smoke/runs.csv --out results/final/smoke/plots
```

## Notes

- If `best_delta.csv` has no entry for a network, Δ-stepping uses 4 × the mean road time, and
  a `WARNING_fallback_delta.txt` file appears in that network's log folder.
- Rerunning a job overwrites its logs in `results/final/logs/<Network>/`.
- Data: Barcelona and GoldCoast come from the local copy of the TransportationNetworks
  repository (`Data/Raw/TransportationNetworks-master/`), copied to `data/raw/Barcelona/`
  and `data/raw/GoldCoast/`. The GoldCoast files were renamed so the converter finds them:
  `Goldcoast_network_2016_01.tntp` → `GoldCoast_net.tntp` and
  `Goldcoast_trips_2016_01.tntp` → `GoldCoast_trips.tntp`. GoldCoast's trip entries sum to
  139,256.43 while its header says 139,253, which the converter reports as a warning.
