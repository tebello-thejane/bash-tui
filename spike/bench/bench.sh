#!/usr/bin/env bash
W=200 H=50 N=$((W*H))
declare -a prev cur
for ((i=0;i<N;i++)); do prev[i]="x"; cur[i]="x"; done
# change 5% of cells
for ((i=0;i<N;i+=20)); do cur[i]="y"; done

t0=$EPOCHREALTIME
out=""
for ((i=0;i<N;i++)); do
  if [[ ${cur[i]} != "${prev[i]}" ]]; then
    printf -v esc '\e[%d;%dH' $((i/W+1)) $((i%W+1))
    out+="$esc${cur[i]}"
  fi
done
t1=$EPOCHREALTIME
echo "diff 10k cells (5% changed): $(( (${t1/./}-${t0/./})/1000 )) ms"

# full repaint string build
t0=$EPOCHREALTIME
out=""
for ((i=0;i<N;i++)); do out+="${cur[i]}"; done
t1=$EPOCHREALTIME
echo "concat 10k cells: $(( (${t1/./}-${t0/./})/1000 )) ms"

# row-string diff (rows as strings, compare 50 strings)
declare -a prow crow
for ((r=0;r<H;r++)); do printf -v prow[r] '%*s' $W ''; crow[r]=${prow[r]}; done
crow[7]="changed${crow[7]:7}"
t0=$EPOCHREALTIME
for k in {1..100}; do
for ((r=0;r<H;r++)); do [[ ${crow[r]} == "${prow[r]}" ]] || : ; done
done
t1=$EPOCHREALTIME
echo "row-diff 50 rows x100: $(( (${t1/./}-${t0/./})/1000 )) ms"

# fork cost
t0=$EPOCHREALTIME
for k in {1..200}; do x=$(:); done
t1=$EPOCHREALTIME
echo "200 subshells: $(( (${t1/./}-${t0/./})/1000 )) ms"

# function call cost
f(){ :; }
t0=$EPOCHREALTIME
for ((k=0;k<10000;k++)); do f; done
t1=$EPOCHREALTIME
echo "10k function calls: $(( (${t1/./}-${t0/./})/1000 )) ms"

# read -t key timeout granularity
s='日本語abc'; echo "\${#s} of '日本語abc' = ${#s} (display width is 9)"
