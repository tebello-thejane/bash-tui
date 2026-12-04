#!/usr/bin/env bash
# Interactive demo of the core spike. Run in a real terminal (truecolor + ?2026).
#   ↑/↓ move selection   +/- gradient height   p popup   q quit
set -u
here=${BASH_SOURCE%/*}
source "$here/core.sh" || exit 1

tui::init

# ---- styles and palettes (once) ----
tui::rgb 230 230 230;               S_TXT=$REPLY
tui::rgb 120 120 140;               S_DIM=$REPLY
tui::rgb 80 220 120 '' '' '' 1;     S_OK=$REPLY
tui::rgb 255 180 60 '' '' '' 1;     S_WARN=$REPLY
tui::rgb 20 20 30 120 200 255 1;    S_HI=$REPLY
tui::rgb 255 255 255 40 40 90 1;    S_BAR=$REPLY
tui::rgb 255 255 255 90 40 120 1;   S_POP=$REPLY

declare -a PALE=()
for ((i = 0; i < 256; i++)); do
  s=$((i % 86 * 3))
  case $((i / 86)) in
    0) r=$((255 - s)) g=$s b=0 ;;
    1) r=0 g=$((255 - s)) b=$s ;;
    *) r=$s g=0 b=$((255 - s)) ;;
  esac
  PALE[i]=$'\e[0;48;2;'"$r;$g;${b}m "
done

names=(alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima)
declare -i sel=0 gh=8 popup=0 frame=0 quit=0
declare -i t_last=${EPOCHREALTIME/./} fps_frames=0 fps=0 fps_t=${EPOCHREALTIME/./}
declare -i draw_us=0 flush_us=0

draw() {
  local -i y x i W=TUI_W H=TUI_H top
  local e pad
  printf -v pad '%*s' "$W" ''
  tui::put 0 0 "$pad" "$S_BAR"
  tui::put 0 0 " bash-tui core spike  ${W}x${H}  ${fps} fps  draw ${draw_us}us  flush ${flush_us}us  ${TUI_LAST_BYTES}B" "$S_BAR"
  # gradient: per-cell work every frame (the honest general case for canvases)
  for ((y = 1; y <= gh && y < H - 1; y++)); do
    e=''
    for ((x = 0; x < W; x++)); do e+=${PALE[(x + y * 2 + frame * 3) & 255]}; done
    tui::put_encoded 0 "$y" "$W" "$e"
  done
  top=gh+1
  for ((y = top; y < H - 1; y++)); do
    i=y-top
    if (( i == sel )); then
      tui::put 0 "$y" "$pad" "$S_HI"
      tui::put 1 "$y" "▶ $i  ${names[i % 12]}-$i   日本語 ⣿⣷⣯  selected" "$S_HI"
    else
      tui::put 1 "$y" "  $i" "$S_DIM"
      tui::put 8 "$y" "${names[i % 12]}-$i" "$S_TXT"
      tui::put 24 "$y" "日本語 ⣿⣷⣯" "$S_TXT"
      if (( i % 3 )); then tui::put 38 "$y" "● ok" "$S_OK"; else tui::put 38 "$y" "▲ warn" "$S_WARN"; fi
    fi
  done
  if (( popup )); then
    local -i px=W/2-20 py=gh/2
    (( py < 1 )) && py=1
    for ((y = py; y < py + 5; y++)); do tui::put "$px" "$y" "${pad:0:40}" "$S_POP"; done
    tui::put $((px + 2)) $((py + 2)) "popup drawn over the gradient" "$S_POP"
  fi
  tui::put 0 $((H - 1)) " ↑/↓ select   +/- gradient rows ($gh)   p popup   q quit" "$S_DIM"
}

key() { # read one key with timeout $1 (seconds); sets K
  K=''
  local c rest
  IFS= read -rsn1 -t "$1" c || return 0
  if [[ $c == $'\e' ]]; then
    # read the rest of a CSI/SS3 sequence up to its final byte (0x40-0x7e)
    IFS= read -rsn1 -t 0.002 rest || { K=esc; return 0; }
    c+=$rest
    if [[ $rest == '[' || $rest == O ]]; then
      while IFS= read -rsn1 -t 0.002 rest; do
        c+=$rest
        [[ $rest == [@-~] ]] && break
      done
    fi
    case $c in
      $'\e[A' | $'\eOA') K=up ;;
      $'\e[B' | $'\eOB') K=down ;;
      *) K=seq ;;
    esac
  else
    K=$c
  fi
}

declare -i budget=16667 t0 t1 t2 now wait_us
while (( ! quit )); do
  tui::poll_resize || true
  t0=${EPOCHREALTIME/./}
  tui::clear
  draw
  t1=${EPOCHREALTIME/./}
  tui::flush
  t2=${EPOCHREALTIME/./}
  draw_us=t1-t0 flush_us=t2-t1
  frame+=1 fps_frames+=1
  if (( t2 - fps_t >= 1000000 )); then fps=fps_frames fps_frames=0 fps_t=t2; fi
  (( wait_us = budget - (t2 - t0) ))
  (( wait_us < 1000 )) && wait_us=1000
  printf -v wt '0.%06d' "$wait_us"
  key "$wt"
  case $K in
    q) quit=1 ;;
    up) (( sel > 0 )) && sel+=-1 ;;
    down) sel+=1; (( sel > TUI_H - gh - 3 )) && sel=TUI_H-gh-3 ;;
    +) (( gh < TUI_H - 3 )) && gh+=1 ;;
    -) (( gh > 0 )) && gh+=-1 ;;
    p) popup=!popup ;;
  esac
done
