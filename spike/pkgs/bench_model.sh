#!/usr/bin/env bash
# Benchmarks for pkgs/model.sh. Output: results/pkgs-model-bench.log (also printed).
# Harness code may use $( ) / externals; the library calls timed here do not.
ROOT=$(cd "${BASH_SOURCE%/*}/.." && pwd)
FIX=${FIX:-${PKGS_ROOT:?set PKGS_ROOT to a pkgs checkout}/tui-fixtures/jsonl-full.txt}
LOG=$ROOT/results/pkgs-model-bench.log
TMP=${TMPDIR:-/tmp}/pkgs-model-bench.$$
mkdir -p "$ROOT/results"
[[ -f $ROOT/core.sh ]] && source "$ROOT/core.sh" 2>/dev/null
source "$ROOT/pkgs/model.sh"
exec > >(tee "$LOG") 2>&1

us() { echo $((${EPOCHREALTIME/./} - $1)); }
ms() { local v=$1; printf '%d.%03d' $((v / 1000)) $((v % 1000)); }

# Replica of tests/perf.rs big_envelope(n), written to a file.
gen_envelope() {
  local n=$1 f=$2 i src srcs=(apt cargo npm loose) req sep='' pk=''
  {
    printf '{"schema":1,"generated_at":"2026-09-23T15:40:12+02:00","sources":['
    for s in "${srcs[@]}"; do printf '%s{"id":"%s","label":"%s","available":true,"enabled":true}' "$sep" "$s" "$s"; sep=,; done
    printf '],"packages":['
    sep=''
    for ((i = 0; i < n; i++)); do
      src=${srcs[i % 4]}
      ((i % 5 != 0)) && req=true || req=false
      printf '%s{"name":"package-%04d-%s","version":"1.%d.%d","source":"%s","scope":"user","path":"/home/user/.local/share/%s/bin/tool-%d","bins":["tool-%d","t%d"],"installed_at":"2026-0%d-1%dT10:44:00+02:00","installed_at_basis":"manager","requested":%s,"origin":null,"commands":{"remove":"x %d"},"extra":{},"instance_id":"id-%d"}' \
        "$sep" "$i" "$src" $((i % 40)) $((i % 7)) "$src" "$src" "$i" "$i" "$i" $((1 + i % 9)) $((i % 10)) "$req" "$i" "$i"
      sep=,
    done
    printf ']}\n'
  } >"$f"
}

echo "# pkgs model bench  $(date +%Y-%m-%dT%H:%M:%S%z)  bash $BASH_VERSION  LC_ALL=$LC_ALL"
echo

echo "## load (jsonl-full.txt, 499 rows), 3 runs"
for r in 1 2 3; do
  t=$EPOCHREALTIME; t=${t/./}
  pk::load_jsonl "$FIX"
  echo "load_jsonl run $r: $(ms "$(us "$t")") ms  N=$PK_N"
done
pk::set_now 2026-09-23T18:30:00+02:00
echo

echo "## sort, 499 rows (PK_ORDER built; 1st = cold, then 4 warm calls, ms)"
for key in name version installed source; do
  for rev in 0 1; do
    line=''
    for r in 1 2 3 4 5; do
      ((r == 1)) && { _NORD_OK=0 _VK_OK=0; _SORT_CACHE=(); }   # run 1 is cold
      t=$EPOCHREALTIME; t=${t/./}
      pk::sort "$key" "$rev"
      line+="$(ms "$(us "$t")") "
    done
    echo "sort $key rev=$rev: $line"
  done
done
echo

filter_bench() {  # label, rows already loaded
  local label=$1 q c rounds=7 r t d
  local -A worst=() best=()
  local -a keys=(p pk pk1 pk1t)
  pk::sort name 0
  for ((r = 0; r < rounds; r++)); do
    _FSIG=''           # drop the cached base: every round starts like a fresh view
    pk::filter '' all
    q=''
    for c in p k 1 t; do
      q+=$c
      t=$EPOCHREALTIME; t=${t/./}
      pk::filter "$q" all
      d=$(us "$t")
      [[ -z ${worst[$q]-} || $d -gt ${worst[$q]} ]] && worst[$q]=$d
      [[ -z ${best[$q]-} || $d -lt ${best[$q]} ]] && best[$q]=$d
      ((r == 0)) && echo "$label first round: query '$q' -> $PK_VIS_N rows, $(ms "$d") ms"
    done
  done
  local w=0
  for q in "${keys[@]}"; do
    echo "$label '$q': best $(ms "${best[$q]}") ms, worst $(ms "${worst[$q]}") ms over $rounds rounds"
    ((${worst[$q]} > w)) && w=${worst[$q]}
  done
  echo "$label worst keystroke: $(ms "$w") ms (budget 16 ms applies to the 2000-row run)"
  # non-narrowing case: a fresh, unrelated query typed in one go (no cached candidate set)
  pk::filter '' all
  t=$EPOCHREALTIME; t=${t/./}
  pk::filter pk1t all
  echo "$label cold full query 'pk1t' (no narrowing): $(ms "$(us "$t")") ms -> $PK_VIS_N rows"
  t=$EPOCHREALTIME; t=${t/./}
  pk::filter '' all
  echo "$label clear query: $(ms "$(us "$t")") ms"
}

echo "## filter per keystroke, 499 rows (fixture), recent view too"
pk::load_jsonl "$FIX"
pk::set_now 2026-09-23T18:30:00+02:00
filter_bench "499"
t=$EPOCHREALTIME; t=${t/./}; pk::filter '' recent; echo "499 recent view, empty query: $(ms "$(us "$t")") ms -> $PK_VIS_N rows"
echo

echo "## filter per keystroke, 2000 rows (perf.rs replica, typing p k 1 t)"
gen_envelope 2000 "$TMP.json"
t=$EPOCHREALTIME; t=${t/./}
pk::load_envelope "$TMP.json"
echo "load_envelope 2000 rows: $(ms "$(us "$t")") ms  N=$PK_N"
pk::set_now 2026-09-23T15:40:12+02:00
filter_bench "2000"
rm -f "$TMP.json"
