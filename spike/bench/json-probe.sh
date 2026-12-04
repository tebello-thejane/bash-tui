#!/usr/bin/env bash
# Probe: pure-bash field extraction from the pkgs JSONL fixture (no jq).
# Splits each line into package records with one patsub, then one regex per field.
# Not a full JSON parser: ignores escaped quotes, nesting beyond the fields read.
export LC_ALL=C
f=$1
t0=$EPOCHREALTIME
declare -a NAME VER SRC INST
n=0
re_name='"name": "([^"]*)"' re_ver='"version": ("([^"]*)"|null)' re_src='"source": "([^"]*)"' re_inst='"installed_at": ("([^"]*)"|null)'
while IFS= read -r line; do
  [[ $line == '{"event": "source"'* ]] || continue
  pk=${line#*'"packages": ['}
  pk=${pk//'}, {"name": '/$'\n''{"name": '}
  while IFS= read -r rec; do
    [[ $rec =~ $re_name ]] || continue
    NAME[n]=${BASH_REMATCH[1]}
    [[ $rec =~ $re_ver ]] && VER[n]=${BASH_REMATCH[2]}
    [[ $rec =~ $re_src ]] && SRC[n]=${BASH_REMATCH[1]}
    [[ $rec =~ $re_inst ]] && INST[n]=${BASH_REMATCH[2]}
    ((n++))
  done <<< "$pk"
done < "$f"
t1=$EPOCHREALTIME
echo "records=$n  time=$(( (${t1/./}-${t0/./})/1000 )) ms  first=${NAME[0]} ${VER[0]} ${SRC[0]} ${INST[0]}  last=${NAME[n-1]} ${SRC[n-1]}"
