#!/usr/bin/env bash
# Headless scenarios for the core spike. Usage: ./scenarios.sh SCENARIO W H FRAMES OUTDIR
#   SCENARIO: idle | dash | grad | half | egrad | ehalf (e* = pre-encoded path)
# Writes OUTDIR/SCENARIO.stream (every byte sent), .rows/.styles (final back buffer, raw),
# .sgr (id<TAB>params) and appends one TSV line of timings to OUTDIR/timings.tsv.
set -euo pipefail
here=${BASH_SOURCE%/*}
source "$here/core.sh"

scn=$1 W=$2 H=$3 N=$4 dir=$5
exec 3>"$dir/$scn.stream"
TUI_FD=3
tui::resize "$W" "$H"

# ---- palettes (built once) ----
declare -a PAL=()
hue() { # i(0..255) -> REPLY id, truecolor background from an integer hue wheel
  local -i h=$1 s=h%86*3 r g b
  case $((h / 86)) in
    0) r=255-s g=s b=0 ;;
    1) r=0 g=255-s b=s ;;
    *) r=s g=0 b=255-s ;;
  esac
  tui::rgb 255 255 255 "$r" "$g" "$b"
}
for ((i = 0; i < 256; i++)); do hue "$i"; PAL[i]=$REPLY; done

tui::rgb 230 230 230; S_TXT=$REPLY
tui::rgb 120 120 140; S_DIM=$REPLY
tui::rgb 80 220 120 '' '' '' 1; S_OK=$REPLY
tui::rgb 255 180 60 '' '' '' 1; S_WARN=$REPLY
tui::rgb 20 20 30 120 200 255 1; S_HI=$REPLY
tui::rgb 255 255 255 40 40 90 1; S_BAR=$REPLY

printf -v PAD '%*s' "$W" ''
names=(alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima)

draw_dash() { # immediate mode: the whole UI is rebuilt every frame
  local -i f=$1 y i sel; sel='f%(H-3)+1'
  tui::put 0 0 "$PAD" "$S_BAR"
  tui::put 0 0 " bash-tui spike - dashboard  frame $f" "$S_BAR"
  for ((y = 1; y < H - 1; y++)); do
    i=y-1
    if (( y == sel )); then
      tui::put 0 "$y" "$PAD" "$S_HI"
      tui::put 0 "$y" " $i  ${names[i%12]}-$i  日本 ⣿⣷  status" "$S_HI"
    else
      tui::put 0 "$y" " $i" "$S_DIM"
      tui::put 5 "$y" "${names[i%12]}-$i" "$S_TXT"
      tui::put 20 "$y" "日本 ⣿⣷" "$S_TXT"
      if (( i % 3 )); then tui::put 30 "$y" "ok" "$S_OK"; else tui::put 30 "$y" "warn" "$S_WARN"; fi
    fi
  done
  tui::put 0 $((H - 1)) "q quit · tick $((f % 1000))" "$S_DIM"
}

draw_grad() { # every cell a different truecolor background, shifted each frame
  local -i f=$1 y x
  local s
  for ((y = 0; y < H; y++)); do
    s=''
    for ((x = 0; x < W; x++)); do s+=${PAL[(x + y + f * 3) & 255]}; done
    tui::put_cells 0 "$y" "$TUI_BLANK_G" "$s" "$W"
  done
}


declare -a PALE=()
for ((i = 0; i < 256; i++)); do PALE[i]=${TUI_SGRE[${PAL[i]}]}' '; done

draw_egrad() { # same picture as draw_grad, via pre-encoded rows
  local -i f=$1 y x
  local e
  for ((y = 0; y < H; y++)); do
    e=''
    for ((x = 0; x < W; x++)); do e+=${PALE[(x + y + f * 3) & 255]}; done
    tui::put_encoded 0 "$y" "$W" "$e"
  done
}

draw_popup() { # drawn after the gradient, overlapping it
  local -i y
  for ((y = 8; y < 13; y++)); do tui::put 60 "$y" "${PAD:0:40}" "$S_BAR"; done
  tui::put 62 10 "popup over gradient 日本 frame $1" "$S_BAR"
}

declare -i t_draw=0 t_flush=0 bytes=0 f
first_flush=0
for ((f = 0; f < N; f++)); do
  t0=$EPOCHREALTIME
  tui::clear
  case $scn in
    idle) draw_dash 0 ;;
    dash) draw_dash "$f" ;;
    grad) draw_grad "$f" ;;
    half) draw_dash "$f"; H2=$H; H=$((H2 / 2)); draw_grad "$f"; H=$H2; draw_popup "$f" ;;
    ehalf) draw_dash "$f"; H2=$H; H=$((H2 / 2)); draw_egrad "$f"; H=$H2; draw_popup "$f" ;;
    egrad) draw_egrad "$f" ;;
  esac
  t1=$EPOCHREALTIME
  tui::flush
  t2=$EPOCHREALTIME
  if (( f == 0 )); then first_flush=$(( ${t2/./} - ${t1/./} )); continue; fi   # full repaint, reported separately
  t_draw+=$(( ${t1/./} - ${t0/./} ))
  t_flush+=$(( ${t2/./} - ${t1/./} ))
  bytes+=TUI_LAST_BYTES
done
exec 3>&-

n=$((N - 1))
printf '%s\t%dx%d\t%d\t%d\t%d\t%d\t%d\n' "$scn" "$W" "$H" "$n" \
  $((t_draw / n)) $((t_flush / n)) $((bytes / n)) "$first_flush" >> "$dir/timings.tsv"

printf '%s\n' "${TUI_BG[@]}" > "$dir/$scn.rows"
printf '%s\n' "${TUI_BS[@]}" > "$dir/$scn.styles"
for id in "${!TUI_SGR[@]}"; do printf '%s\t%s\n' "$id" "${TUI_SGR[$id]}"; done > "$dir/$scn.sgr"
