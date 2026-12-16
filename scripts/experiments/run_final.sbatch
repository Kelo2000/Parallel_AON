#!/bin/bash
# run_final.sbatch — the whole final experiment as ONE Slurm job.
# It runs everything strictly one after another on one exclusive node:
# first the Δ sweep, then each network, then the tables and plots.
#
# Submit from the project folder, after building the program and writing the network table:
#     make main                      (use: make main MPL=../bin/mpl if mpl is not on PATH)
#     python3 scripts/analysis/network_table.py
#     sbatch scripts/experiments/run_final.sbatch                              # sweep + all five networks
#     sbatch scripts/experiments/run_final.sbatch ChicagoRegional Sydney       # sweep + only these
#     SKIP_SWEEP=1 sbatch scripts/experiments/run_final.sbatch                 # reuse results/final/best_delta.csv
# Print the commands without running anything:
#     DRY_RUN=1 bash scripts/experiments/run_final.sbatch
# Optional settings (environment variables; they reach the job because sbatch exports them):
#     REPEAT=5                          timed AON runs per configuration
#     REPEAT_SLOW_P1=3                  runs for Bellman–Ford and Δ-stepping at P = 1 on SLOW_NETWORKS
#     SLOW_NETWORKS="ChicagoRegional Philadelphia Sydney"
#     PROCS_LIST="1 2 4 8 16 32 64 128" worker counts for the parallel versions
#     SWEEP_FACTORS="0.5 1 2 5 10 20"   Δ = factor x the network's mean road time
#     SWEEP_REPEAT=3                    timed runs per sweep point (at P = 128)
#     SKIP_SWEEP=1                      skip the sweep and use the existing best_delta.csv
#
# Versions (all load trips with the tree walk), and their plot labels:
#   seq       Sequential             AonSeq.aon (one reused workspace), P = 1 only
#   dijkstra  Parallel Dijkstra      AonPar.aon_par with AonSeq.dijkstra
#   bf        Parallel Bellman–Ford  AonPar.aon_par with FrontierBFSinglePass.bf_search
#   delta     Parallel Δ-stepping    AonPar.aon_par with DeltaStepping.delta_search <best delta>
# Every run uses the per-trip check (AonSeq.total_trip_time), the per-road
# total and conservation. Only the AON call is timed.
#
# Logs, one per run, each wrapped in /usr/bin/time -v:
#   results/final/logs/sweep/<Network>/delta_x<factor>.log
#   results/final/logs/<Network>/<version>_p<P>.log
#   results/final/logs/<Network>/machine_<job id>.txt    host, CPU model, cores, date
# At the end: results/final/{best_delta,sweep,runs,summary}.csv and results/final/plots/.
#
# Estimated duration (from the earlier methods job on the same node type): sweep ~10 min,
# Barcelona ~2 min, GoldCoast ~40 min, ChicagoRegional ~66 min, Philadelphia ~45 min,
# Sydney ~2.5 h; about 5.3 h in all. The time limit below leaves room for that.
#
#SBATCH --job-name=aon-final
#SBATCH --partition=compute
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --mem=128G
#SBATCH --time=12:00:00
#SBATCH --output=results/final/slurm-final-%j.out

set -u

# Work from the project folder (sbatch: where it was submitted; bash: two levels up).
if [ -n "${SLURM_SUBMIT_DIR:-}" ] && [ -d "${SLURM_SUBMIT_DIR}/scripts/experiments" ]; then
  cd "$SLURM_SUBMIT_DIR"
else
  cd "$(dirname "$0")/../.."
fi

export REPEAT="${REPEAT:-5}"
export REPEAT_SLOW_P1="${REPEAT_SLOW_P1:-3}"
export SLOW_NETWORKS="${SLOW_NETWORKS:-ChicagoRegional Philadelphia Sydney}"
export PROCS_LIST="${PROCS_LIST:-1 2 4 8 16 32 64 128}"
export DRY_RUN="${DRY_RUN:-0}"
SWEEP_FACTORS="${SWEEP_FACTORS:-0.5 1 2 5 10 20}"
SWEEP_REPEAT="${SWEEP_REPEAT:-3}"
SKIP_SWEEP="${SKIP_SWEEP:-0}"

# Networks: the arguments, or all five, smallest first.
if [ "$#" -gt 0 ]; then
  NETWORKS="$*"
else
  NETWORKS="Barcelona GoldCoast ChicagoRegional Philadelphia Sydney"
fi

# Sanity checks.
source scripts/experiments/common.sh
if [ "$DRY_RUN" != 1 ]; then check_ready; fi
for net in $NETWORKS; do
  if [ ! -f "data/processed/$net.graph" ] || [ ! -f "data/processed/$net.demand" ]; then
    echo "ERROR: data/processed/$net.graph / .demand not found"; exit 1
  fi
  if [ -z "$(mean_road_time "$net")" ]; then
    echo "ERROR: $net is not in $NETWORKS_CSV; run: python3 scripts/analysis/network_table.py $NETWORKS"; exit 1
  fi
done
for p in $PROCS_LIST 128; do
  if [ "$p" -gt "$(nproc)" ]; then
    echo "WARNING: procs $p > $(nproc) available CPUs; that timing will be misleading."
  fi
done

echo "final experiment: job ${SLURM_JOB_ID:-local}, networks: $NETWORKS"
echo "repeat $REPEAT (P = 1 Bellman–Ford/Δ-stepping on $SLOW_NETWORKS: $REPEAT_SLOW_P1), procs $PROCS_LIST"

# The Δ sweep (Parallel Δ-stepping at P = 128), then pick_delta.py writes best_delta.csv.
if [ "$SKIP_SWEEP" = 1 ]; then
  echo "== skipping the sweep; using $BEST_DELTA_CSV"
else
  echo "== delta sweep"
  NETWORKS="$NETWORKS" FACTORS="$SWEEP_FACTORS" PROCS=128 REPEAT="$SWEEP_REPEAT" \
    bash scripts/experiments/sweep_delta.sh
fi

# The main runs, one network after another.
for net in $NETWORKS; do
  echo "== $net"
  bash scripts/experiments/run_network.sh "$net"
done

# Tables and plots from all logs so far.
if [ "$DRY_RUN" != 1 ]; then
  python3 scripts/analysis/parse_logs.py
  python3 scripts/analysis/plots.py
fi
echo "final experiment finished: $(date -Is)"
