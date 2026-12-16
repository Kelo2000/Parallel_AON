#!/bin/bash
# run_network.sh — all main-experiment runs for one network, strictly one after another.
# Called by run_final.sbatch for each network. It can also be run directly for a quick
# local test (not a measurement):
#     PROCS_LIST="1 2" REPEAT=1 OUT_ROOT=results/final/smoke bash scripts/experiments/run_network.sh Barcelona
#
# Order: Sequential at P = 1, then Parallel Dijkstra, Parallel Bellman–Ford and Parallel
# Δ-stepping, each at every P in PROCS_LIST (smallest first). Δ-stepping uses the delta
# from results/final/best_delta.csv. Every run is wrapped in /usr/bin/time -v and logged to
#   results/final/logs/<Network>/<version>_p<P>.log
# The machine (host, CPU model, cores, date) is recorded at the start in
#   results/final/logs/<Network>/machine_<job id>.txt

set -u

# Settings. Each can be overridden from the environment.
REPEAT="${REPEAT:-5}"                      # timed AON runs per configuration
REPEAT_SLOW_P1="${REPEAT_SLOW_P1:-3}"      # runs for Bellman–Ford and Δ-stepping at P = 1 on SLOW_NETWORKS
SLOW_NETWORKS="${SLOW_NETWORKS:-ChicagoRegional Philadelphia Sydney}"
PROCS_LIST="${PROCS_LIST:-1 2 4 8 16 32 64 128}"
FALLBACK_FACTOR="${FALLBACK_FACTOR:-4}"    # delta = this times the mean road time if best_delta.csv lacks the network

net="${1:?usage: run_network.sh <Network>}"
source scripts/experiments/common.sh
check_ready
[ -f "data/processed/$net.graph" ] || { echo "ERROR: data/processed/$net.graph not found"; exit 1; }

out="$LOG_ROOT/$net"
record_machine "$out/machine_${SLURM_JOB_ID:-local}.txt"

delta=$(best_delta "$net")
if [ -z "$delta" ]; then
  delta=$(times_factor "$FALLBACK_FACTOR" "$(mean_road_time "$net")")
  msg="WARNING: no delta for $net in $BEST_DELTA_CSV; using $FALLBACK_FACTOR x mean road time = $delta"
  if [ "${DRY_RUN:-0}" = 1 ]; then
    echo "$msg (dry run: the sweep would normally have written it)"
  else
    mkdir -p "$out"
    echo "$msg" | tee "$out/WARNING_fallback_delta.txt"
  fi
fi
echo "delta for $net: $delta"

is_slow=0
for s in $SLOW_NETWORKS; do [ "$s" = "$net" ] && is_slow=1; done

# How many timed runs a configuration gets.
repeats_for() {
  local version="$1" p="$2"
  if [ "$is_slow" = 1 ] && [ "$p" = 1 ] && { [ "$version" = bf ] || [ "$version" = delta ]; }; then
    echo "$REPEAT_SLOW_P1"
  else
    echo "$REPEAT"
  fi
}

run_one "$out/seq_p1.log" 1 "data/processed/$net" -version seq -repeat "$REPEAT"

for version in dijkstra bf delta; do
  for p in $PROCS_LIST; do
    extra=()
    [ "$version" = delta ] && extra=(-delta "$delta")
    run_one "$out/${version}_p$p.log" "$p" "data/processed/$net" \
      -version "$version" "${extra[@]}" -repeat "$(repeats_for "$version" "$p")"
  done
done
echo "done: $net"
