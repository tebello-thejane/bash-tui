#!/usr/bin/env bash
# Headless checks of the components added for the pkgs-tui spike.
source "${BASH_SOURCE%/*}/core.sh" || exit 1
declare -i pass=0 fail=0
ok() { if [[ $2 == "$3" ]]; then pass+=1; else fail+=1; printf 'FAIL %s\n  want [%s]\n  got  [%s]\n' "$1" "$3" "$2"; fi; }
lw() { local s=${TUI_LC//$'\1'/}; REPLY="$s|$TUI_LW|${#TUI_LS}"; }

tui::split 30 L1 L1 M3 L1; ok split-v "${TUI_SPLIT[*]}" "0 1 1 1 2 27 29 1"
tui::split 120 L24 M20; ok split-h "${TUI_SPLIT[*]}" "0 24 24 96"
tui::split 82 P50 P50; ok split-p "${TUI_SPLIT[*]}" "0 41 41 41"
tui::split 83 P50 P50; ok split-p-odd "${TUI_SPLIT[*]}" "0 41 41 42"
tui::split 10 L8 M5; ok split-over "${TUI_SPLIT[*]}" "0 8 8 2"
tui::split 5 L4 L4; ok split-shrink "${TUI_SPLIT[*]}" "0 4 4 1"

tui::resize 40 6
tui::ln; tui::ln_add "hello" ; tui::ln_fit 8; lw; ok fit-pad "$REPLY" "hello   |8|16"
tui::ln; tui::ln_add "hello world"; tui::ln_fit 8; lw; ok fit-cut "$REPLY" "hello w…|8|16"
tui::ln; tui::ln_add "ab日本"; tui::ln_fit 4; lw; ok fit-wide "$REPLY" "ab… |4|8"
tui::ln; tui::ln_add "ab日本"; tui::ln_fit 5; lw; ok fit-wide2 "$REPLY" "ab日…|5|10"
tui::ln; tui::ln_add_left "/usr/local/bin/agent" 13; lw; ok left "$REPLY" "…al/bin/agent|13|26"
tui::ln; tui::ln_add_left "/usr/bin/rg" 13; lw; ok left-fits "$REPLY" "/usr/bin/rg|11|22"

tui::clear
tui::block 0 0 12 4
tui::ln; tui::ln_add " Src "; tui::block_title 0 0 12
tui::ln; tui::ln_add " s ▲ "; tui::block_title 0 0 12 right
tui::block 12 0 10 6
tui::vscroll 20 1 4 0 10 "$TUI_DEF" "$TUI_DEF"
tui::ln; tui::ln_add "clipped-line-xyz"; tui::ln_put 13 1 7
exec {null}>/dev/null; TUI_FD=$null; tui::flush
mapfile -t rows < <(tui::dump)
ok block0 "${rows[0]}" "╭ Src  s ▲ ╮╭────────╮                  "
ok block1 "${rows[1]}" "│          ││clipped┃│                  "
ok block3 "${rows[3]}" "╰──────────╯│       ││                  "
ok block5 "${rows[5]}" "            ╰────────╯                  "
tui::ln; tui::ln_add "ab"; tui::ln_add "hello world"; tui::ln_fit 8 "" 2; tui::ln_add "|"; lw; ok fit-from "$REPLY" "abhello w…||11|22"
tui::ln; tui::ln_cell "hello world" 8; tui::ln_cell "ab" 4; tui::ln_cell "日本語" 4; tui::ln_cell "" 2; lw; ok cell "$REPLY" "hello w…ab  日…   |18|36"
tui::ln; tui::ln_cell_left "/usr/local/bin/agent" 13; tui::ln_cell_left "/usr/bin/rg" 13; lw; ok cell-left "$REPLY" "…al/bin/agent/usr/bin/rg  |26|52"
tui::clear; tui::put 0 0 ''; tui::put 0 1 $'\2\3'; tui::put 0 2 after; tui::flush   # an empty text used to end the script
mapfile -t rows < <(tui::dump)
ok put-empty "${rows[0]// /}${rows[1]// /}|${rows[2]%% *}" "|after"
printf 'pass %d fail %d\n' "$pass" "$fail"
(( fail == 0 ))
