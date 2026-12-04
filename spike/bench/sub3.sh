#!/usr/bin/env bash
# usage: sub3.sh <locale>   — direct loops (no eval), 20k iterations, ns/op minus empty-loop baseline
export LC_ALL=$1
F=$'\1'
N=20000
ms(){ echo $(( (${2/./}-${1/./})*1000/N )); }
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do :; done; t1=$EPOCHREALTIME; base=$(ms $t0 $t1)
r(){ printf '%-34s %6d ns/op\n' "$1" $(( $2 - base )); }
printf -v a '%*s' 200 ''; cj=${a// /伬}; a=${a// /x}; c=$a; cj2=$cj
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${a:150:1}; done; t1=$EPOCHREALTIME; r "ascii200 \${a:150:1}" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${cj:150:1}; done; t1=$EPOCHREALTIME; r "cjk200 \${s:150:1}" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ $a == "$c" ]]; done; t1=$EPOCHREALTIME; r "ascii200 row ==" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ $cj == "$cj2" ]]; done; t1=$EPOCHREALTIME; r "cjk200 row ==" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ ${a:0:100} == "${c:0:100}" ]]; done; t1=$EPOCHREALTIME; r "ascii prefix100 ==" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ ${cj:0:100} == "${cj2:0:100}" ]]; done; t1=$EPOCHREALTIME; r "cjk prefix100 ==" $(ms $t0 $t1)
printf -v w '%*s' 800 ''; w=${w// /x}; w2=$w
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${w:600:4}; done; t1=$EPOCHREALTIME; r "800B \${w:600:4}" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ ${w:0:400} == "${w2:0:400}" ]]; done; t1=$EPOCHREALTIME; r "800B prefix400 ==" $(ms $t0 $t1)
t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${w//$F/}; done; t1=$EPOCHREALTIME; r "800B strip fillers" $(ms $t0 $t1)
