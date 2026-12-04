#!/usr/bin/env bash
# Keystroke-to-frame cost of the whole app (filter + render + flush to /dev/null),
# mirroring tui-rust/tests/perf.rs: 200x60, type "/" then "pk1t", worst keystroke.
# usage: ./bench_ui.sh [REPS]   -> stdout; run it with output into results/
here=${BASH_SOURCE%/*}
FIXTURE=${FIXTURE:-${PKGS_ROOT:?set PKGS_ROOT to a pkgs checkout}/tui-fixtures/jsonl-full.txt}
SYN=$here/../results/synth-2000.jsonl
REPS=${1:-3}

gen() { # perf.rs big_envelope(2000), as a --jsonl stream
  local -a src=(apt cargo npm loose)
  local s i out
  {
    printf '{"event": "start", "schema": 1, "generated_at": "2026-09-23T15:40:12+02:00", "sources": ['
    printf '{"id": "apt", "label": "apt", "available": true, "enabled": true}, {"id": "cargo", "label": "cargo", "available": true, "enabled": true}, {"id": "npm", "label": "npm", "available": true, "enabled": true}, {"id": "loose", "label": "loose", "available": true, "enabled": true}]}\n'
    for s in 0 1 2 3; do
      out=''
      for ((i = s; i < 2000; i += 4)); do
        [[ -n $out ]] && out+=', '
        printf -v p '{"name": "package-%04d-%s", "version": "1.%d.%d", "source": "%s", "scope": "user", "path": "/home/user/.local/share/%s/bin/tool-%d", "bins": ["tool-%d", "t%d"], "installed_at": "2026-0%d-1%dT10:44:00+02:00", "installed_at_basis": "manager", "requested": %s, "origin": null, "commands": {"remove": "x %d"}, "extra": {}, "instance_id": "id-%d"}' \
          "$i" "${src[s]}" $((i % 40)) $((i % 7)) "${src[s]}" "${src[s]}" "$i" "$i" "$i" $((1 + i % 9)) $((i % 10)) "$( ((i % 5)) && echo true || echo false)" "$i" "$i"
        out+=$p
      done
      printf '{"event": "source", "source": {"id": "%s", "label": "%s", "available": true, "enabled": true, "count": 500, "duration_ms": 1, "error": null}, "packages": [%s]}\n' "${src[s]}" "${src[s]}" "$out"
    done
    printf '{"event": "end", "exit": 0}\n'
  } > "$SYN"
}
[[ -s $SYN ]] || gen

one() { # FILE W H KEYS...
  local file=$1 w=$2 h=$3; shift 3
  source "$here/../core.sh" && source "$here/model.sh" && source "$here/app.sh" && source "$here/ui.sh" || return 2
  local -i t0 t1 t2 worst=0 sum=0 n=0 d
  t0=${EPOCHREALTIME/./}
  pk::load_jsonl "$file"; pk::set_now 2026-09-23T18:30:00+02:00
  A_CLIP_FN=: A_HOME=/home/user
  ui::theme rgb; ui::glyphs 0; tui::resize "$w" "$h"; app::init; app::rebuild
  exec {null}>/dev/null; TUI_FD=$null
  ui::render; tui::flush
  t1=${EPOCHREALTIME/./}
  printf '  first frame (load+init+render+flush) %6d us, %d rows\n' $((t1 - t0)) "$PK_N"
  local k; local -a per=()
  for k in "$@"; do
    t1=${EPOCHREALTIME/./}
    app::on_key "$k"; ui::render; tui::flush
    t2=${EPOCHREALTIME/./}
    d=t2-t1; per+=("$k:$d"); (( d > worst )) && worst=d
  done
  printf '  keys %s\n  worst %d us, visible %d\n' "${per[*]}" "$worst" "$PK_VIS_N"
}
for ((r = 1; r <= REPS; r++)); do
  echo "rep $r"
  echo " fixture 499, 120x30, filter /rg then nav"; ( one "$FIXTURE" 120 30 / r g j j j esc j j G g )
  echo " fixture 499, 200x60, perf.rs keys";       ( one "$FIXTURE" 200 60 / p k 1 t )
  echo " synth 2000, 200x60, perf.rs keys";        ( one "$SYN" 200 60 / p k 1 t )
  echo " synth 2000, 200x60, nav";                 ( one "$SYN" 200 60 j j j pgdn pgdn G g s s )
done
