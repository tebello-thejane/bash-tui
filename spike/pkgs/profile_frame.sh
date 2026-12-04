#!/usr/bin/env bash
# Where does one frame go? Times each ui:: section and flush for a 'j' keystroke.
# usage: ./profile_frame.sh FILE W H
here=${BASH_SOURCE%/*}
source "$here/../core.sh"; source "$here/model.sh"; source "$here/app.sh"; source "$here/ui.sh"
pk::load_jsonl "$1"; pk::set_now 2026-09-23T18:30:00+02:00
A_CLIP_FN=: A_HOME=/home/user
ui::theme rgb; ui::glyphs 0; tui::resize "$2" "$3"; app::init; app::rebuild
exec {null}>/dev/null; TUI_FD=$null
ui::render; tui::flush
declare -A T=()
for f in ui::header ui::filter ui::sidebar ui::table ui::details ui::footer ui::colmax ui::row pk::filter pk::positions ui::marked tui::_render_row tui::_emit tui::flush app::rebuild; do
  eval "_orig_${f//:/_}() $(declare -f "$f" | tail -n +2)"
  eval "$f() { local -i _t=\${EPOCHREALTIME/./}; _orig_${f//:/_} \"\$@\"; T[$f]=\$(( \${T[$f]:-0} + \${EPOCHREALTIME/./} - _t )); }"
done
KEYS=(${4:-j j j}); app::on_key "${PRE:-j}"; ui::render; tui::flush
for r in 0 1 2; do
  T=()
  t0=${EPOCHREALTIME/./}; app::on_key "${KEYS[r]}"; t1=${EPOCHREALTIME/./}
  ui::render; t2=${EPOCHREALTIME/./}; tui::flush; t3=${EPOCHREALTIME/./}
  declare -i nr=0; for ((y=0;y<TUI_H;y++)); do [[ ${TUI_KEY[y]-} == "${PREV[y]-}" ]] || nr+=1; done; PREV=("${TUI_KEY[@]}"); printf "changed-rows %d " $nr
  printf 'rep %d: key %d  render %d  flush %d  bytes %d |' $r $((t1-t0)) $((t2-t1)) $((t3-t2)) $TUI_LAST_BYTES
  for f in "${!T[@]}"; do printf ' %s=%d' "${f#ui::}" "${T[$f]}"; done; echo
done
