# Parallel AON traffic assignment in MaPLe

Course project for *Programming Parallel Algorithms* (NYU, Fall 2026).

**All-or-nothing (AON) assignment:** given a road network with fixed travel times and an
origin–destination (OD) trip table, find one shortest-path tree per origin, put every OD pair's
trips on its shortest path, and add up the trips on each road. This project parallelizes that
kernel in [MaPLe](https://github.com/MPLLang/mpl):

- **Level 1:** origins in parallel (sequential Dijkstra inside each).
- **Level 2:** parallel shortest paths (frontier Bellman–Ford, Δ-stepping).
- **Combining:** atomic compare-and-swap additions into one shared flow array.

Full details: [`docs/PROJECT_REPORT.md`](docs/PROJECT_REPORT.md).

## Commands

All commands are run from the project folder:

```bash
cd /scratch/ltl2113/Parallel_Algo/Parallel_AON
```

### Data conversion (TNTP → `data/processed/`)

Raw networks come from <https://github.com/bstabler/TransportationNetworks>. Put each network
folder, unchanged, in `data/raw/` (e.g. `data/raw/SiouxFalls/SiouxFalls_net.tntp`).

```bash
# Convert one network (output: data/processed/<Prefix>.graph and .demand)
python3 scripts/convert_tntp.py data/raw/Braess-Example     # tiny 4-node example
python3 scripts/convert_tntp.py data/raw/SiouxFalls
python3 scripts/convert_tntp.py data/raw/Chicago-Sketch
python3 scripts/convert_tntp.py data/raw/Eastern-Massachusetts
python3 scripts/convert_tntp.py data/raw/chicago-regional   # large trips file (66 MB), takes a while
python3 scripts/convert_tntp.py data/raw/Anaheim            # after copying Anaheim into data/raw/

# Convert every folder in data/raw/
make data
```

Each run prints a summary. Check it against the expected numbers
(full table in [`docs/PROJECT_REPORT.md`](docs/PROJECT_REPORT.md), Section 4):

| Network | nodes | links | zones | first_thru (0-based) | OD pairs kept | total trips | sum free-flow time |
|---|---|---|---|---|---|---|---|
| SiouxFalls | 24 | 76 | 24 | 0 | 528 | 360600.00 | 314.0000 |
| Anaheim | 416 | 914 | 38 | 38 | 1406 | 104694.40 | 806.4710 |

### Build

```bash
make main                       # build ./main
make test                       # build ./test
make MPL=../bin/mpl main        # if mpl is not on PATH (same for test)
make clean                      # remove the ./main and ./test binaries
```

### Run

```bash
# Load <prefix>.graph + .demand, benchmark sequential AON R times (default 5), run checks.
# Only the AON runs are the benchmark; load and checks are timed separately.
./main @mpl procs <P> -- <prefix> [-version seq|par] [-repeat R]   # seq = baseline (default), par = origins in parallel
./main @mpl procs 1  -- data/processed/ChicagoRegional -version seq -repeat 5   # sequential baseline
./main @mpl procs 16 -- data/processed/ChicagoRegional -version par -repeat 5   # parallel, 16 workers
./main @mpl procs 1 -- tests/tiny/guide -repeat 1              # expect 3750.0, flows 300 350 0 600 0 500
./main @mpl procs 1 -- data/processed/SiouxFalls -repeat 5     # expect total travel time 3176000.0, PASS
```

### Experiments (speedup + peak memory)

```bash
make main                                                   # build first; the job never rebuilds
sbatch scripts/run_experiments.sbatch                       # ALL networks in data/processed/: seq P=1, par P=1..128, 10 runs each
sbatch scripts/run_experiments.sbatch ChicagoSketch ChicagoRegional   # only the networks you name
PROCS_LIST="1 2 4" REPEAT=3 bash scripts/run_experiments.sbatch SiouxFalls   # quick test on a node you already have
squeue -u $USER                                             # is the job still running?
cat results/timings/slurm-<jobid>.out                       # progress + summary table

# Re-make tables and plots from an existing job folder
python3 scripts/plot.py results/timings/<date-time>
python3 scripts/plot.py results/timings/<date-time> --drop-first   # leave out warm-up run 1
```

Outputs: logs in `results/timings/<date-time>/<Network>/`; `runs.csv` (every run) and
`configs.csv` (mean, std, peak memory, checks) in `results/timings/<date-time>/`;
`speedup_vs_seq.png`, `self_speedup.png`, `runtime.png`, `memory.png` (one curve per network)
in `results/plots/<date-time>/`.

## Layout and dependency rule

- `lib/` — mpllib (course version, never edited)
- `src/common/` — shared code; uses only `lib/`
- `src/seq/` — sequential code; uses `common/`
- `src/par/` — parallel code; uses `common/`, may call `seq/`
- `src/main.sml` — driver
- `tests/`, `scripts/`, `data/`, `results/`, `docs/`, `report/`

`main.mlb` / `test.mlb` list files in the order lib → common → seq → par → main (or tests).
