#!/usr/bin/env bash
# Where does tui::put spend its time, and how fast is string equality? 200x50 buffer.
here=${BASH_SOURCE%/*}/..
source "$here/core.sh"
tui::resize 200 50
tui::rgb 200 200 200; S=$REPLY
N=2000
us(){ echo $(( (${2/./}-${1/./})*1000/N )); }
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do :; done; t1=$EPOCHREALTIME; base=$(us $t0 $t1)
r(){ printf '%-40s %7d ns\n' "$1" $(( $2 - base )); }
txt='charlie-23'
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do tui::put 5 7 "$txt" "$S"; done; t1=$EPOCHREALTIME; r "tui::put ascii10" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do tui::cells "$txt"; done; t1=$EPOCHREALTIME; r "  tui::cells ascii10" $(us $t0 $t1)
tui::cells "$txt"; c=$REPLY; st=${TUI_REP[$S]:0:20}
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do tui::put_cells 5 7 "$c" "$st" 10; done; t1=$EPOCHREALTIME; r "  tui::put_cells n=10" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do tui::put 20 7 "日本 ⣿⣷" "$S"; done; t1=$EPOCHREALTIME; r "tui::put utf8 (7 cols)" $(us $t0 $t1)
f0(){ :; }; f5(){ :; }
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do f5 a b c d e; done; t1=$EPOCHREALTIME; r "empty fn, 5 args" $(us $t0 $t1)
g=${TUI_BG[7]}
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${TUI_BG[7]}; done; t1=$EPOCHREALTIME; r "copy 800B array elem" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do TUI_BG[7]=${g:0:20}$c${g:60}; done; t1=$EPOCHREALTIME; r "splice row (2 substr + assign)" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${TUI_REP[$S]:0:20}; done; t1=$EPOCHREALTIME; r "assoc REP substr" $(us $t0 $t1)
h=$g
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ $g == "$h" ]]; done; t1=$EPOCHREALTIME; r "[[ == ]] 800B equal" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [ "$g" = "$h" ]; done; t1=$EPOCHREALTIME; r "[ = ] 800B equal" $(us $t0 $t1)
printf -v big '%*s' 10400 ''; big2=$big
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ $big == "$big2" ]]; done; t1=$EPOCHREALTIME; r "[[ == ]] 10.4KB equal" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [ "$big" = "$big2" ]; done; t1=$EPOCHREALTIME; r "[ = ] 10.4KB equal" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${big:5000:2000}; done; t1=$EPOCHREALTIME; r "substr 2KB of 10.4KB" $(us $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${c//????/'\e[0;38;2;100;100;100m'&}; done; t1=$EPOCHREALTIME; r "patsub ???? prefix-SGR (10 cells)" $(us $t0 $t1)
