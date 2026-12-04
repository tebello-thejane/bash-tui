#!/usr/bin/env bash
# Headless golden renders: drive the app with keys, draw one frame, compare the text
# (trailing spaces trimmed, as tests/common/mod.rs does) with tui-rust/tests/golden.
# usage: ./golden.sh [CASE...]   cases: all all_filter_rg all_end recent compact help
here=${BASH_SOURCE%/*}
GOLDEN=${GOLDEN:-${PKGS_ROOT:?set PKGS_ROOT to a pkgs checkout}/tui-rust/tests/golden}
FIXTURE=${FIXTURE:-${PKGS_ROOT:?set PKGS_ROOT to a pkgs checkout}/tui-fixtures/jsonl-full.txt}
# The Rust harness's pretend home and pkgs path (tests/common/mod.rs), read rather than copied
H_RS=$(<"${PKGS_ROOT}/tui-rust/tests/common/mod.rs")
re='home: "([^"]*)"'; [[ $H_RS =~ $re ]] && G_HOME=${BASH_REMATCH[1]}
re='pkgs_bin: Some\("([^"]*)"'; [[ $H_RS =~ $re ]] && G_BIN=${BASH_REMATCH[1]}
OUT=${OUT:-$here/../results/golden}
mkdir -p "$OUT"
declare -A CASES=(
  [all]="120 30"
  [all_filter_rg]="120 30 / r g"
  [all_end]="120 30 G"
  [recent]="120 30 n"
  [compact]="70 20"
  [help]="120 34 ?"
)
run_case() { # NAME W H KEYS...
  local name=$1 w=$2 h=$3; shift 3
  source "$here/../core.sh" && source "$here/model.sh" && source "$here/app.sh" && source "$here/ui.sh" || return 2
  local -i t0 t1 t2 t3
  t0=${EPOCHREALTIME/./}
  pk::load_jsonl "$FIXTURE"
  pk::set_now 2026-09-23T18:30:00+02:00
  A_CLIP_NAME=recorder A_CLIP_FN=: A_VERSION=0.2.0
  A_HOME=$G_HOME A_PKGS_BIN=$G_BIN
  ui::theme mono; ui::glyphs 0
  tui::resize "$w" "$h"
  app::init
  app::rebuild
  t1=${EPOCHREALTIME/./}
  local k; for k in "$@"; do app::on_key "$k"; done
  t2=${EPOCHREALTIME/./}
  ui::render
  exec {null}>/dev/null; TUI_FD=$null; tui::flush
  t3=${EPOCHREALTIME/./}
  local line
  while IFS= read -r line; do printf '%s\n' "${line%"${line##*[! ]}"}"; done < <(tui::dump) > "$OUT/$name.txt"
  printf '%s load+init %d us, keys %d us, first frame %d us\n' "$name" $((t1 - t0)) $((t2 - t1)) $((t3 - t2)) >&2
}
declare -i pass=0 fail=0
for c in "${@:-all all_filter_rg all_end recent compact help}"; do
  for name in $c; do
    ( run_case "$name" ${CASES[$name]} )
    if diff -u "$GOLDEN/$name.txt" "$OUT/$name.txt" > "$OUT/$name.diff"; then pass+=1; echo "PASS $name"
    else fail+=1; echo "FAIL $name ($OUT/$name.diff)"; fi
  done
done
echo "pass $pass fail $fail"
