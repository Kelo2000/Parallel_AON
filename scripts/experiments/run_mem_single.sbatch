#!/bin/bash
# run_mem_single.sbatch — a copy of run_final.sbatch that runs every configuration with a single
# timed AON run (-repeat 1), to see whether the peak memory of the final experiments comes from
# one AON run or grows with the repeated runs. The checks stay on, so each run still loads the
# network, runs AON once and checks the flows.
# It uses the same binary, the same flags and the same Δ values as the final experiments
# (results/final/best_delta.csv is copied to results/mem_single/best_delta.csv), and runs no Δ sweep.
# It asks for a node of the same type (bergamo, AMD EPYC 9754) as the final experiments.
# Every run is wrapped in /usr/bin/time -v, strictly one after another, and logged to
#   results/mem_single/logs/<Network>/<version>_p<P>.log
#
# Submit from the project folder, after building the program:
#     mkdir -p results/mem_single && sbatch scripts/experiments/run_mem_single.sbatch
# Print the commands without running anything:
#     DRY_RUN=1 bash scripts/experiments/run_mem_single.sbatch
# Then compare with the final experiments:
#     python3 scripts/analysis/compare_mem_single.py
#
# Estimated duration (from the final job, with one run instead of three or five): about 2.5 h.
#
#SBATCH --job-name=aon-mem-single
#SBATCH --partition=compute
#SBATCH --constraint=bergamo
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --mem=128G
#SBATCH --time=8:00:00
#SBATCH --output=results/mem_single/slurm-mem-single-%j.out

set -u

# Work from the project folder (sbatch: where it was submitted; bash: two levels up).
if [ -n "${SLURM_SUBMIT_DIR:-}" ] && [ -d "${SLURM_SUBMIT_DIR}/scripts/experiments" ]; then
  cd "$SLURM_SUBMIT_DIR"
else
  cd "$(dirname "$0")/../.."
fi

export OUT_ROOT=results/mem_single
export REPEAT=1
export REPEAT_SLOW_P1=1
export PROCS_LIST="${PROCS_LIST:-1 2 4 8 16 32 64 128}"
export DRY_RUN="${DRY_RUN:-0}"

# Networks: the arguments, or all five, smallest first.
if [ "$#" -gt 0 ]; then
  NETWORKS="$*"
else
  NETWORKS="Barcelona GoldCoast ChicagoRegional Philadelphia Sydney"
fi

# Sanity checks, and the Δ values of the final experiments.
source scripts/experiments/common.sh
if [ "$DRY_RUN" != 1 ]; then
  check_ready
  mkdir -p "$OUT_ROOT"
  cp results/final/best_delta.csv "$BEST_DELTA_CSV"
fi
for net in $NETWORKS; do
  if [ ! -f "data/processed/$net.graph" ] || [ ! -f "data/processed/$net.demand" ]; then
    echo "ERROR: data/processed/$net.graph / .demand not found"; exit 1
  fi
done

echo "single-run memory check: job ${SLURM_JOB_ID:-local}, networks: $NETWORKS"
echo "repeat 1, procs $PROCS_LIST"

# The runs, one network after another.
for net in $NETWORKS; do
  echo "== $net"
  bash scripts/experiments/run_network.sh "$net"
done
echo "single-run memory check finished: $(date -Is)"
