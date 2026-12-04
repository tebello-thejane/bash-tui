#!/usr/bin/env bash
# Does cost grow linearly or quadratically with length? LC_ALL=C, bash 5.2.
export LC_ALL=C; shopt -s patsub_replacement
N=200
us(){ echo $(( (${2/./}-${1/./})/N )); }
for len in 10 40 160 640; do
  printf -v t '%*s' $len ''; t=${t// /a}
  u=${t//?/&$'\1\1\1'}
  t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${t//?/&$'\1\1\1'}; done; t1=$EPOCHREALTIME; a=$(us $t0 $t1)
  t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${u//$'\1'/}; done; t1=$EPOCHREALTIME; b=$(us $t0 $t1)
  t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do x=${t//[[:cntrl:]]/}; done; t1=$EPOCHREALTIME; c=$(us $t0 $t1)
  t0=$EPOCHREALTIME; for ((i=0;i<N;i++)); do [[ $t == *[$'\x80'-$'\xff']* ]]; done; t1=$EPOCHREALTIME; d=$(us $t0 $t1)
  printf 'len=%4d  pad ?->4B %6d us | strip \\1 (4x len) %6d us | strip cntrl %6d us | non-ascii test %5d us\n' $len $a $b $c $d
done
for n in 1000 4000 16000; do
  t0=$EPOCHREALTIME; out=''; for ((i=0;i<n;i++)); do out+='0123456789012345678901234567890123'; done; t1=$EPOCHREALTIME
  printf 'out+= %5d x 34B: %6d us total (%d us/append)\n' $n $(( (${t1/./}-${t0/./}) )) $(( (${t1/./}-${t0/./})/n ))
done
