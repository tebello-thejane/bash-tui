#!/usr/bin/env bash
export LC_ALL=C.UTF-8
printf -v a '%*s' 200 ''; a=${a// /x}
c=${a//x/伬}
t(){ local s=$1 lbl=$2; local t0=$EPOCHREALTIME; for ((i=0;i<10000;i++)); do x=${s:150:1}; done; local t1=$EPOCHREALTIME; echo "$lbl: $(( (${t1/./}-${t0/./})/10 )) ns/op"; }
t "$a" "ascii \${s:150:1}"
t "$c" "cjk   \${s:150:1}"
m="${a:0:100}${c:0:100}"; t "$m" "mixed \${s:150:1}"
# run-length via %%
s="${c:0:100}${a:0:100}"; t0=$EPOCHREALTIME; for ((i=0;i<10000;i++)); do r=${s%%[!伬]*}; done; t1=$EPOCHREALTIME; echo "cjk %%[!X]* (run=100): $(( (${t1/./}-${t0/./})/10 )) ns/op len=${#r}"
s="${a:0:100}${c:0:100}"; t0=$EPOCHREALTIME; for ((i=0;i<10000;i++)); do r=${s%%[!x]*}; done; t1=$EPOCHREALTIME; echo "ascii %%[!X]* (run=100): $(( (${t1/./}-${t0/./})/10 )) ns/op len=${#r}"
t0=$EPOCHREALTIME; for ((i=0;i<10000;i++)); do n=${#c}; done; t1=$EPOCHREALTIME; echo "\${#cjk200}: $(( (${t1/./}-${t0/./})/10 )) ns/op"
t0=$EPOCHREALTIME; for ((i=0;i<10000;i++)); do [[ ${c:0:100} == "${c:0:100}" ]]; done; t1=$EPOCHREALTIME; echo "cjk prefix-100 compare: $(( (${t1/./}-${t0/./})/10 )) ns/op"
