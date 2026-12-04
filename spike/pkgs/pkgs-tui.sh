#!/usr/bin/env bash
# pkgs-tui in pure bash (spike): browse the pkgs inventory, copy commands (OSC 52).
# usage: pkgs-tui.sh [--jsonl FILE] [--pkgs-bin PATH] [--color auto|rgb|ansi|none]
#                    [--ascii] [--view all|recent] [QUERY]
set -u
here=${BASH_SOURCE%/*}
source "$here/../core.sh" && source "$here/model.sh" && source "$here/app.sh" && source "$here/ui.sh" || exit 1

jsonl='' bin=${PKGS_BIN:-} color=auto ascii=0 view=all query=''
while (( $# )); do
  case $1 in
    --jsonl) jsonl=$2; shift ;;
    --pkgs-bin) bin=$2; shift ;;
    --color) color=$2; shift ;;
    --ascii) ascii=1 ;;
    --view) view=$2; shift ;;
    -h | --help) sed -n '2,4p' "$0"; exit 0 ;;
    -*) echo "pkgs-tui: unknown option $1" >&2; exit 1 ;;
    *) query=$1 ;;
  esac
  shift
done
[[ -t 1 ]] || { echo "pkgs-tui: stdout is not a terminal" >&2; exit 1; }

case $color in
  rgb) depth=rgb ;; ansi) depth=ansi ;; none) depth=mono ;;
  *)
    if [[ -n ${NO_COLOR:-} || ${TERM:-} == dumb ]]; then depth=mono
    elif [[ ${COLORTERM:-} == truecolor || ${COLORTERM:-} == 24bit || -n ${WT_SESSION:-} || ${TERM:-} == *-direct ]]; then depth=rgb
    else depth=ansi; fi ;;
esac

# data: a JSONL file, or one blocking `pkgs list --jsonl` run before the UI starts
if [[ -z $jsonl ]]; then
  [[ -z $bin ]] && bin=$(type -P pkgs)
  [[ -x $bin ]] || { echo "pkgs-tui: pkgs not found (--pkgs-bin, PKGS_BIN or PATH)" >&2; exit 4; }
  jsonl=${TMPDIR:-/tmp}/pkgs-tui.$$.jsonl
  trap 'rm -f "$jsonl"' EXIT
  printf 'pkgs-tui: collecting the inventory...\n' >&2
  "$bin" list --jsonl > "$jsonl"
fi
t0=${EPOCHREALTIME/./}
pk::load_jsonl "$jsonl"
PK_NOW=$EPOCHSECONDS
A_HOME=$HOME A_PKGS_BIN=$bin A_VERSION=0.0.1-bash
app::init
ui::theme "$depth"; ui::glyphs "$ascii"
tui::init
[[ -n $jsonl && $jsonl == "${TMPDIR:-/tmp}/pkgs-tui.$$.jsonl" ]] && trap 'tui::restore; rm -f "$jsonl"' EXIT
A_FILTER=$query
app::set_view "$view"; app::rebuild
declare -i first=1 n
while (( ! A_QUIT )); do
  tui::poll_resize || true
  app::tick
  ui::render
  tui::flush
  if (( first )); then first=0; T_FIRST=$(( ${EPOCHREALTIME/./} - t0 )); fi
  if [[ -n $A_TOAST ]]; then to=0.2; else to=1; fi
  if tui::key "$to"; then
    app::on_key "$TUI_K"
    for ((n = 0; n < 64 && ! A_QUIT; n++)); do tui::key 0.001 || break; app::on_key "$TUI_K"; done
  fi
  PK_NOW=$EPOCHSECONDS
done
