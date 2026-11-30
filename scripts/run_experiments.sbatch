#!/bin/bash
# run_experiments.sbatch — Milestone 7. Benchmark sequential vs parallel AON
# on every converted network (or the ones you name).
#
# Submit from the project folder (build ./main first):
#     make main
#     sbatch scripts/run_experiments.sbatch                          # ALL networks in data/processed/
#     sbatch scripts/run_experiments.sbatch ChicagoSketch ChicagoRegional   # only these
# Or run directly on a node you already have (e.g. inside srun):
#     PROCS_LIST="1 2 4" REPEAT=3 bash scripts/run_experiments.sbatch SiouxFalls
# Optional settings (environment variables):
#     REPEAT=10                          timed AON runs per invocation
#     PROCS_LIST="1 2 4 8 16 32 64 128"  worker counts for the parallel version
#
# What it does, for each network (smallest first):
#   1. seq at procs 1, then par at every P in PROCS_LIST, each with -repeat $REPEAT,
#      each wrapped in /usr/bin/time -v (for the maximum resident set size).
#   2. Saves one log per invocation in results/timings/<date-time>/<Network>/.
# Then it calls scripts/plot.py on results/timings/<date-time>/, which writes
# runs.csv, configs.csv and the plots (one curve per network) in
# results/plots/<date-time>/.
# It only calls ./main; it never changes or rebuilds any code.
#
#SBATCH --job-name=aon-bench
#SBATCH --partition=compute
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --mem=128G
#SBATCH --time=07:59:59
#SBATCH --output=results/timings/slurm-%j.out

set -u

# Work from the project folder (sbatch: where it was submitted; bash: script's parent).
if [ -n "${SLURM_SUBMIT_DIR:-}" ]; then
  cd "$SLURM_SUBMIT_DIR"
else
  cd "$(dirname "$0")/.."
fi

REPEAT="${REPEAT:-10}"
PROCS_LIST="${PROCS_LIST:-1 2 4 8 16 32 64 128}"

# ---- which networks ------------------------------------------------------
# Default: every data/processed/<Name> that has both .graph and .demand.
if [ "$#" -gt 0 ]; then
  CANDIDATES="$*"
else
  CANDIDATES=$(for g in data/processed/*.graph; do basename "$g" .graph; done)
fi
# Keep the ones with both files, sorted by number of links (line 2, field 2 of .graph).
NETWORKS=$(
  for n in $CANDIDATES; do
    if [ -f "data/processed/$n.graph" ] && [ -f "data/processed/$n.demand" ]; then
      echo "$(sed -n 2p "data/processed/$n.graph" | awk '{print $2}') $n"
    else
      echo "WARNING: skipping $n (data/processed/$n.graph / .demand not found)" >&2
    fi
  done | sort -n | awk '{print $2}'
)

# ---- sanity checks -------------------------------------------------------
if [ ! -x ./main ]; then
  echo "ERROR: ./main not found. Build it first: make main (or make MPL=../bin/mpl main)"
  exit 1
fi
if [ -z "$NETWORKS" ]; then
  echo "ERROR: no networks to run. Convert some first (make data)."
  exit 1
fi
CPUS=$(nproc)
for P in $PROCS_LIST; do
  if [ "$P" -gt "$CPUS" ]; then
    echo "WARNING: procs $P > $CPUS available CPUs; that timing will be misleading."
  fi
done

STAMP=$(date +%Y%m%d-%H%M%S)
OUT="results/timings/$STAMP"
mkdir -p "$OUT"

# ---- record the setup ----------------------------------------------------
{
  echo "networks    $(echo $NETWORKS)"
  echo "date        $(date)"
  echo "host        $(hostname)"
  echo "cpus        $CPUS"
  echo "slurm_job   ${SLURM_JOB_ID:-none}"
  echo "git_commit  $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "repeat      $REPEAT"
  echo "procs_list  $PROCS_LIST"
} > "$OUT/info.txt"
cat "$OUT/info.txt"

# ---- one invocation: network + version + worker count -> one log -------
run_one () {
  local net="$1" version="$2" procs="$3"
  local log="$OUT/$net/${version}_p${procs}.log"
  echo "== $net  $version  procs $procs"
  /usr/bin/time -v ./main @mpl procs "$procs" -- "data/processed/$net" \
      -version "$version" -repeat "$REPEAT" > "$log" 2>&1
  # short progress line: times + checks
  grep -E "AON median|PASS|FAIL|error" "$log" | sed 's/^/     /'
}

for NET in $NETWORKS; do
  mkdir -p "$OUT/$NET"
  run_one "$NET" seq 1
  for P in $PROCS_LIST; do
    run_one "$NET" par "$P"
  done
done

# ---- tables + plots ------------------------------------------------------
python3 scripts/plot.py "$OUT"
