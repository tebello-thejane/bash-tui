#!/usr/bin/env bash
export LC_ALL=C
F=$'\1'
b(){ local lbl=$1; shift; local t0=$EPOCHREALTIME; for ((i=0;i<10000;i++)); do eval "$1"; done; local t1=$EPOCHREALTIME; printf '%-44s %6d ns/op\n' "$lbl" $(( (${t1/./}-${t0/./})/10 )); }
# baseline loop with eval
b "baseline (eval :)" ':'
printf -v a '%*s' 800 ''; a=${a// /x}           # 200 cells x 4 bytes
c=$a
b "C: \${a:600:4}" 'x=${a:600:4}'
b "C: prefix-400B compare" '[[ ${a:0:400} == "${c:0:400}" ]]'
b "C: whole-row 800B compare" '[[ $a == "$c" ]]'
b "C: strip fillers 800B" 'x=${a//$F/}'
t='Hello, world. The quick brown fox jumps!'
b "C: patsub pad 40 ascii to 4B cells" 'x=${t//[$'"'"'\x02'"'"'-$'"'"'\x7f'"'"']/&$F$F$F}'
x=${t//[$'\x02'-$'\x7f']/&$F$F$F}; echo "   padded len=${#x} (expect 160)"
u='日本 ─│ ⣿é'
y=${u//[$'\x02'-$'\x7f']/&$F$F$F}
y=${y//[$'\xc0'-$'\xdf'][$'\x80'-$'\xbf']/&$F$F}
y=${y//[$'\xe0'-$'\xef'][$'\x80'-$'\xbf'][$'\x80'-$'\xbf']/&$F}
echo "   utf8 '$u' -> ${#y} bytes ($(( ${#y}/4 )) cells), stripped='${y//$F/}'"
b "C: utf8 3-pass pad (10 chars)" 'y=${u//[$'"'"'\x02'"'"'-$'"'"'\x7f'"'"']/&$F$F$F}; y=${y//[$'"'"'\xc0'"'"'-$'"'"'\xdf'"'"'][$'"'"'\x80'"'"'-$'"'"'\xbf'"'"']/&$F$F}; y=${y//[$'"'"'\xe0'"'"'-$'"'"'\xef'"'"'][$'"'"'\x80'"'"'-$'"'"'\xbf'"'"'][$'"'"'\x80'"'"'-$'"'"'\xbf'"'"']/&$F}'
f(){ local LC_ALL=en_US.UTF-8; :; }
b "local LC_ALL switch in function" 'f'
