#!/usr/bin/env bash
# Break down flush cost for one 200-cell row with a unique style per cell.
here=${BASH_SOURCE%/*}/..
source "$here/core.sh"
set -f
tui::resize 200 50
declare -a PAL
for ((i=0;i<256;i++)); do tui::rgb 255 255 255 $i $((255-i)) 128; PAL[i]=$REPLY; done
s=''; for ((x=0;x<200;x++)); do s+=${PAL[x]}; done
g=$TUI_BLANK_G st=$s
N=50
us(){ echo $(( (${2/./}-${1/./})/N )); }
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do tui::put_cells 0 3 "$TUI_BLANK_G" "$s" 200; done; t1=$EPOCHREALTIME; echo "put_cells (record)          $(us $t0 $t1) us"
tui::clear; tui::put_cells 0 3 "$TUI_BLANK_G" "$s" 200
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do tui::_render_row 3; done; t1=$EPOCHREALTIME; echo "_render_row                 $(us $t0 $t1) us"
fg=$TUI_BLANK_G fs=${s:2}xx
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do lo=0 hi=200; while (( hi - lo > 1 )); do mid=(lo+hi)/2; if [[ ${g:0:mid*4} == "${fg:0:mid*4}" && ${st:0:mid*2} == "${fs:0:mid*2}" ]]; then lo=mid; else hi=mid; fi; done; done; t1=$EPOCHREALTIME; echo "binary search (one side)    $(us $t0 $t1) us"
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do seg=${g//????/&$'\3'}; IFS=$'\3' ga=($seg); seg=${st//??/&$'\3'}; IFS=$'\3' sa=($seg); done; t1=$EPOCHREALTIME; echo "split to arrays             $(us $t0 $t1) us"
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do line=''; cur=''; for ((k=0;k<200;k++)); do sid=${sa[k]}; [[ $sid == "$cur" ]] || { line+=${TUI_SGRE[$sid]}; cur=$sid; }; line+=${ga[k]}; done; done; t1=$EPOCHREALTIME; echo "per-cell emit loop          $(us $t0 $t1) us  (${#line} B)"
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do x=${line//$'\1'/}; done; t1=$EPOCHREALTIME; echo "strip fillers               $(us $t0 $t1) us"
declare -a PALE; for ((i=0;i<256;i++)); do PALE[i]=${TUI_SGRE[${PAL[i]}]}' '; done
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do e=''; for ((x=0;x<200;x++)); do e+=${PALE[x]}; done; done; t1=$EPOCHREALTIME; echo "pre-encoded row build       $(us $t0 $t1) us  (${#e} B)"
t0=$EPOCHREALTIME; for ((j=0;j<N;j++)); do e=''; for ((x=0;x<200;x++)); do s2+=${PAL[x]}; done; s2=''; done; t1=$EPOCHREALTIME; echo "style-id row build (draw)   $(us $t0 $t1) us"
