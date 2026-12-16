#!/bin/bash
# sweep_delta.sh — choose the delta for Parallel Δ-stepping on each network.
#
# For every network, it runs Parallel Δ-stepping at P = 128 with delta equal to each
# factor in FACTORS times that network's mean road time (from results/final/networks.csv),
# REPEAT timed runs each. Every run is wrapped in /usr/bin/time -v and logged to
#   results/final/logs/sweep/<Network>/delta_x<factor>.log
# The runs happen strictly one after another. At the end it calls
# scripts/analysis/pick_delta.py, which writes results/final/best_delta.csv (fastest median per
# network) and results/final/sweep.csv (the full sweep).
# With OUT_ROOT set, everything goes under that folder instead of results/final.
#
# Called by run_final.sbatch. A quick local test on a small network (not a measurement):
#     NETWORKS=Barcelona PROCS=1 REPEAT=1 OUT_ROOT=results/final/smoke bash scripts/experiments/sweep_delta.sh

set -u

# Settings. Each can be overridden from the environment.
NETWORKS="${NETWORKS:-Barcelona GoldCoast ChicagoRegional Philadelphia Sydney}"
FACTORS="${FACTORS:-0.5 1 2 5 10 20}"
PROCS="${PROCS:-128}"
REPEAT="${REPEAT:-3}"

source scripts/experiments/common.sh
check_ready
record_machine "$LOG_ROOT/sweep/machine_${SLURM_JOB_ID:-local}.txt"

for net in $NETWORKS; do
  mean=$(mean_road_time "$net")
  if [ -z "$mean" ]; then echo "ERROR: $net is not in $NETWORKS_CSV"; continue; fi
  for f in $FACTORS; do
    d=$(times_factor "$f" "$mean")
    run_one "$LOG_ROOT/sweep/$net/delta_x$f.log" "$PROCS" \
      "data/processed/$net" -version delta -delta "$d" -repeat "$REPEAT"
  done
done

[ "${DRY_RUN:-0}" = 1 ] || python3 scripts/analysis/pick_delta.py "$LOG_ROOT/sweep" --out "$OUT_ROOT"
