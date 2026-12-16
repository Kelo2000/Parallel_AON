#!/bin/bash
# common.sh — shell helpers shared by the final experiment jobs. Sourced, never run.
# It expects the current folder to be the project folder.

BIN=./main
NETWORKS_CSV=results/final/networks.csv
# OUT_ROOT holds best_delta.csv and the logs. A local test sets OUT_ROOT=results/final/smoke
# so it never touches the real results.
OUT_ROOT="${OUT_ROOT:-results/final}"
LOG_ROOT="$OUT_ROOT/logs"
BEST_DELTA_CSV="$OUT_ROOT/best_delta.csv"

# Stop early with a clear message if the binary or the network table is missing.
check_ready() {
  if [ ! -x "$BIN" ]; then
    echo "ERROR: $BIN not found. Build it first (make main)."; exit 1
  fi
  if [ ! -f "$NETWORKS_CSV" ]; then
    echo "ERROR: $NETWORKS_CSV not found. Run: python3 scripts/analysis/network_table.py"; exit 1
  fi
}

# Write the machine description (host, CPU model, cores, date) to a file and to stdout.
# With DRY_RUN=1 it only prints the file name.
record_machine() {
  local out="$1"
  if [ "${DRY_RUN:-0}" = 1 ]; then echo "   (machine record -> $out)"; return 0; fi
  mkdir -p "$(dirname "$out")"
  {
    echo "job ${SLURM_JOB_ID:-local}"
    echo "host $(hostname)"
    echo "date $(date -Is)"
    echo "nproc $(nproc)"
    lscpu | grep -E '^(Model name|CPU\(s\)|Socket\(s\)|Core\(s\) per socket|Thread\(s\) per core|NUMA node\(s\))'
  } | tee "$out"
}

# Mean road time of a network, from networks.csv.
mean_road_time() {
  awk -F, -v n="$1" 'NR > 1 && $1 == n { print $8 }' "$NETWORKS_CSV"
}

# factor times x, printed with enough digits to be reused exactly.
times_factor() {
  awk -v f="$1" -v x="$2" 'BEGIN { printf "%.10g\n", f * x }'
}

# Best delta of a network, from best_delta.csv (empty if it is not there).
best_delta() {
  [ -f "$BEST_DELTA_CSV" ] || return 0
  awk -F, -v n="$1" 'NR > 1 && $1 == n { print $3 }' "$BEST_DELTA_CSV"
}

# Run one configuration and wait for it to finish, so no two runs overlap.
# Usage: run_one <log file> <procs> <program arguments...>
# The log starts with the host, date and command, then the program output and
# the /usr/bin/time -v report.
# With DRY_RUN=1 it only prints the command.
run_one() {
  local log="$1" procs="$2"
  shift 2
  if [ "${DRY_RUN:-0}" = 1 ]; then
    echo "   $BIN @mpl procs $procs -- $*    > $log"
    return 0
  fi
  mkdir -p "$(dirname "$log")"
  {
    echo "# host $(hostname)"
    echo "# date $(date -Is)"
    echo "# command $BIN @mpl procs $procs -- $*"
  } > "$log"
  local start=$SECONDS
  /usr/bin/time -v "$BIN" @mpl procs "$procs" -- "$@" >> "$log" 2>&1
  local status=$?
  local result
  result=$(grep -h '^RESULT' "$log" | grep -oE 'median_s=[^ ]+|checks=[A-Z]+' | tr '\n' ' ')
  echo "$(date +%H:%M:%S)  $(basename "$(dirname "$log")")/$(basename "$log" .log)  exit $status  ${result:-no RESULT line}  wall $((SECONDS - start))s"
}
