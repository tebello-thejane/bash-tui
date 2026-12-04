#!/usr/bin/env bash
# Run every scenario REPS times at W x H, verify correctness, print the median per scenario.
# usage: ./run_all.sh OUTDIR [W H FRAMES REPS]
set -euo pipefail
here=${BASH_SOURCE%/*}
d=$1 W=${2:-200} H=${3:-50} N=${4:-31} R=${5:-3}
mkdir -p "$d"
rm -f "$d/timings.tsv"
for ((rep = 0; rep < R; rep++)); do
  for s in idle dash half grad ehalf egrad; do "$here/scenarios.sh" "$s" "$W" "$H" "$N" "$d"; done
done
for s in idle dash half grad; do "$here/verify.py" "$d" "$s" "$W" "$H"; done
"$here/verify.py" --same "$d" half ehalf "$W" "$H"
"$here/verify.py" --same "$d" grad egrad "$W" "$H"
echo
printf 'median of %d runs, %dx%d, %d frames each (us/frame)\n' "$R" "$W" "$H" $((N - 1))
printf '%-6s %8s %8s %8s %8s %10s %12s\n' scn draw flush total fps bytes first_flush
for s in idle dash half grad ehalf egrad; do
  mapfile -t rows < <(awk -F'\t' -v s="$s" '$1 == s { print $4 + $5 "\t" $0 }' "$d/timings.tsv" | sort -n)
  IFS=$'\t' read -r tot _ _ _ draw flush bytes first <<< "${rows[${#rows[@]} / 2]}"
  printf '%-6s %8d %8d %8d %8d %10d %12d\n' "$s" "$draw" "$flush" "$tot" $((1000000 / tot)) "$bytes" "$first"
done
