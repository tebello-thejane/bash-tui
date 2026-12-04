#!/usr/bin/env bash
# Tests for pkgs/model.sh. Runs the whole suite twice: plain, then under `set -u` (the way
# pkgs-tui.sh runs). Output: results/pkgs-model-tests.log (also printed).
#   ./test_model.sh            both passes, writes the log
#   ./test_model.sh --suite    one pass in the current shell options (internal)
ROOT=$(cd "${BASH_SOURCE%/*}/.." && pwd)
SELF=$ROOT/pkgs/test_model.sh
FIXD=${PKGS_ROOT:?set PKGS_ROOT to a pkgs checkout}/tui-fixtures
GOLD=${PKGS_ROOT:?set PKGS_ROOT to a pkgs checkout}/tui-rust/tests/golden
ORACLE=$ROOT/pkgs/oracle_model.py
LOG=$ROOT/results/pkgs-model-tests.log

if [[ ${1-} != --suite ]]; then
  mkdir -p "$ROOT/results"
  {
    echo "# pkgs model tests  $(date +%Y-%m-%dT%H:%M:%S%z)  bash $BASH_VERSION"
    echo "## pass 1: default options"
    bash "$SELF" --suite; r1=$?
    echo "## pass 2: set -u (bash -u)"
    bash -u "$SELF" --suite; r2=$?
    echo "## overall: pass1 exit $r1, pass2 exit $r2"
    ((r1 == 0 && r2 == 0))
  } 2>&1 | tee "$LOG"
  exit "${PIPESTATUS[0]}"
fi

[[ -f $ROOT/core.sh ]] && source "$ROOT/core.sh" 2>/dev/null
source "$ROOT/pkgs/model.sh"
TMPD=$(mktemp -d "${TMPDIR:-/tmp}/pkgs-model-test.XXXXXX")
echo "shell options: $-"
declare -i PASS=0 FAILN=0

ok() { PASS+=1; echo "PASS $1"; }
bad() { FAILN+=1; echo "FAIL $1${2:+ :: $2}"; }
eq() {  # name got want
  if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1" "got [${2//$'\n'/\\n}] want [${3//$'\n'/\\n}]"; fi
}
show() { local x=$1; x=${x//$US/<US>}; x=${x//$RS/<RS>}; REPLY=$x; }

# ---------------------------------------------------------------- time (timefmt.rs tests)
for c in '1970-01-01T00:00:00+00:00|0' '1970-01-01T02:00:00+02:00|0' '2026-09-23T15:40:12+02:00|1790170812' \
  '2026-09-23T13:40:12Z|1790170812' '2026-09-23T13:40:12.250Z|1790170812' '2026-09-23T08:40:12-05:00|1790170812' \
  '2026-09-23T15:40:12+0200|1790170812' '2024-02-29T00:00:00+00:00|1709164800' '2026-09-23T15:40:12|NONE' \
  '2026-13-23T15:40:12+02:00|NONE' 'yesterday|NONE' '|NONE'; do
  ts=${c%|*} want=${c##*|}
  if pk::epoch "$ts"; then got=$REPLY; else got=NONE; fi
  eq "epoch [$ts]" "$got" "$want"
done
pk::epoch '2026-09-23T15:40:12+02:00:30' && bad "epoch rejects 3-part offset" "accepted $REPLY" || ok "epoch rejects 3-part offset"
pk::epoch '2026-09-23T15:40:1+02:00' && bad "epoch rejects 1-digit seconds" "accepted $REPLY" || ok "epoch rejects 1-digit seconds"
pk::epoch '2026-09-23T15:40+02:00'; eq "epoch accepts seconds-less stamp" "$REPLY" 1790170800

PK_NOW=1000000000
for c in '0|now' '59|now' '60|1m ago' '3599|59m ago' "$((5 * 3600))|5h ago" "$((47 * 3600))|47h ago" \
  "$((6 * 86400))|6d ago" "$((59 * 86400))|59d ago" "$((90 * 86400))|3mo ago" "$((2 * 365 * 86400 + 5))|2y ago" '-500|now'; do
  age=${c%|*}
  pk::relative $((PK_NOW - age))
  eq "relative age $age" "$REPLY" "${c#*|}"
done
pk::absolute '2026-09-23T10:44:00+02:00'; eq "absolute" "$REPLY" '23 Sep 2026 10:44'
pk::absolute_short '2026-09-03T09:04:00+02:00'; eq "absolute_short pads the day" "$REPLY" ' 3 Sep 09:04'
pk::absolute nope && bad "absolute rejects junk" || ok "absolute rejects junk"
PK_NOW=100000; pk::recency 99000; eq "recency day" "$REPLY" 0
PK_NOW=1000000; pk::recency $((1000000 - 3 * 86400)); eq "recency week" "$REPLY" 1
PK_NOW=10000000; pk::recency $((10000000 - 20 * 86400)); eq "recency month" "$REPLY" 2
PK_NOW=100000000; pk::recency 0; eq "recency older" "$REPLY" 3
pk::hhmm '2026-09-23T18:21:41+02:00'; eq "hhmm = chars 11..15 of generated_at" "$REPLY" 18:21
pk::set_now '2026-09-23T18:30:00+02:00'; eq "set_now" "$PK_NOW" 1790181000

# ---------------------------------------------------------------- JSON reader (own fixtures)
mk() { local f=$TMPD/$1.jsonl; shift; printf '%s\n' "$@" >"$f"; REPLY=$f; }
START='{"event":"start","schema":1,"generated_at":"2026-09-23T18:21:41+02:00","sources":[{"id":"apt","label":"APT","available":true,"enabled":true},{"id":"brew","label":"Brew","available":true,"enabled":true}]}'
SRC_OK='"source":{"id":"apt","label":"APT","available":true,"enabled":true,"count":1,"duration_ms":7,"error":null}'

mk esc "$START" '{"event":"source",'"$SRC_OK"',"packages":[{"name":"a\"b\\c\/d","version":"1.0","source":"apt","path":"/pé…😀","bins":["x\ty","z"],"installed_at":null,"extra":{"n":null,"e":"","a":[],"b":true,"i":-12,"f":1.5,"l":["x","y"],"o":{"k":1,"j":"v"},"s":"café"}}]}' '{"event":"end","exit":0}'
pk::load_jsonl "$REPLY"; eq "esc: load status" "$?" 0
eq "esc: name unescaped" "${PK_NAME[0]}" 'a"b\c/d'
eq "esc: BMP, astral and surrogate-pair escapes become UTF-8" "${PK_PATH[0]}" "/pé…😀"
eq "esc: bins keep a tab, US-joined" "${PK_BINS[0]}" "x"$'\t'"y${US}z"
eq "esc: extra flat_value, sorted keys" "${PK_EXTRA[0]}" "a${US}–${RS}b${US}true${RS}e${US}–${RS}f${US}1.5${RS}i${US}-12${RS}l${US}x, y${RS}n${US}–${RS}o${US}j=v, k=1${RS}s${US}café"
eq "esc: null installed_at -> empty epoch" "${PK_EPOCH[0]}" ''

mk lone "$START" '{"event":"source",'"$SRC_OK"',"packages":[{"name":"lone\ud800x","source":"apt"},{"name":"nul\u0000x","source":"apt"},{"name":"\udc00y","source":"apt"}]}'
pk::load_jsonl "$REPLY"
printf -v got '%s' "${PK_NAME[0]}"; eq "lone high surrogate -> U+FFFD" "$(printf %s "$got" | od -An -tx1 | tr -d ' \n')" 6c6f6e65efbfbd78
eq "\\u0000 -> U+FFFD" "$(printf %s "${PK_NAME[1]}" | od -An -tx1 | tr -d ' \n')" 6e756cefbfbd78
eq "lone low surrogate -> U+FFFD" "$(printf %s "${PK_NAME[2]}" | od -An -tx1 | tr -d ' \n')" efbfbd79

mk odd "$START" '{"event":"source",'"$SRC_OK"',"packages":[{"name":"back\\\\","source":"apt","version":"2\\"},{"name":"end\\","source":"apt"}]}'
pk::load_jsonl "$REPLY"
eq "even backslash run before the closing quote ends the string" "${PK_NAME[0]}" 'back\\'
eq "version ending in an escaped backslash" "${PK_VER[0]}" '2\'
eq "single trailing backslash" "${PK_NAME[1]}" 'end\'

mk ws "  $START  " '' '   ' '{ "event" : "source" , "source" : {"id":"apt","label":"A","available":true,"enabled":true,"count":2,"duration_ms":1,"error":null} , "packages" : [ { "name" : "w" , "source" : "apt" , "bins" : [ "q" , "r" ] , "unknown" : { "deep" : [ 1 , { "x" : "}" } , "]" ] } , "origin" : "o" } , {"name":"w2","source":"apt"} ] }'
pk::load_jsonl "$REPLY"; eq "whitespace-heavy line: status" "$?" 0
eq "whitespace-heavy line: rows" "$PK_N" 2
eq "unknown nested field skipped, later field kept" "${PK_ORIGIN[0]}" o
eq "bins parsed through spaces" "${PK_BINS[0]}" "q${US}r"
eq "missing optional fields default" "${PK_REQ[1]}|${PK_HASVER[1]}|${PK_SCOPE[1]}|${PK_ORIGIN[1]}" '1|0||'

mk req "$START" '{"event":"source",'"$SRC_OK"',"packages":[{"name":"r","source":"apt","requested":false,"version":null,"bins":null,"commands":null,"extra":null},{"name":"s","source":"apt","version":"","commands":{"remove":"rm","upgrade":"up","info":"in"}}]}'
pk::load_jsonl "$REPLY"
eq "requested:false" "${PK_REQ[0]}" 0
eq "null version: HASVER 0" "${PK_HASVER[0]}" 0
eq "empty-string version: HASVER 1" "${PK_HASVER[1]}" 1
eq "commands" "${PK_RM[1]}|${PK_UP[1]}|${PK_INFO[1]}" 'rm|up|in'
eq "null bins/commands/extra are empty" "${PK_BINS[0]}|${PK_RM[0]}|${PK_EXTRA[0]}" '||'

mk idk "$START" '{"event":"source",'"$SRC_OK"',"packages":[{"name":"i","source":"apt","path":"/p","instance_id":"id-9"},{"name":"j","source":"apt","path":"/q","extra":{"k":"v"}}]}'
pk::load_jsonl "$REPLY"
eq "PK_ID uses instance_id when present" "${PK_ID[0]}" id-9
[[ -n ${PK_ID[1]} && ${PK_ID[1]} != "${PK_ID[0]}" ]] && ok "PK_ID fallback is non-empty and distinct" || bad "PK_ID fallback"

# ---------------------------------------------------------------- run semantics (app.rs)
mk dup "$START" \
  '{"event":"source","source":{"id":"apt","label":"APT","available":true,"enabled":true,"count":2,"duration_ms":1,"error":null},"packages":[{"name":"one","source":"apt"},{"name":"two","source":"apt"}]}' \
  '{"event":"source","source":{"id":"brew","label":"Brew","available":true,"enabled":true,"count":1,"duration_ms":1,"error":null},"packages":[{"name":"three","source":"brew"}]}' \
  '{"event":"source","source":{"id":"apt","label":"APT","available":true,"enabled":true,"count":1,"duration_ms":2,"error":null},"packages":[{"name":"four","source":"apt"}]}' \
  '{"event":"end","exit":0}'
pk::load_jsonl "$REPLY"
eq "a source reported twice replaces its rows (N)" "$PK_N" 2
eq "rows follow source-event order after replacement" "${PK_NAME[*]}" 'three four'
eq "SRC_ROWS tracks held rows" "${SRC_ROWS[0]}/${SRC_ROWS[1]}" '1/1'
eq "RUN_EXIT" "$RUN_EXIT" 0
eq "RUN_GENERATED" "$RUN_GENERATED" 2026-09-23T18:21:41+02:00

mk err "$START" \
  '{"event":"source","source":{"id":"apt","label":"APT","available":true,"enabled":true,"count":1,"duration_ms":1,"error":null},"packages":[{"name":"keep","source":"apt"}]}' \
  '{"event":"source","source":{"id":"apt","label":"APT","available":true,"enabled":true,"count":0,"duration_ms":1,"error":"boom"},"packages":[]}' \
  '{"event":"end","exit":3}'
pk::load_jsonl "$REPLY"
eq "an errored source leaves its rows alone" "$PK_N:${PK_NAME[0]-}" 1:keep
eq "source error text" "${SRC_ERR[0]}" boom
eq "source state error" "${SRC_STATE[0]}" error
eq "RUN_EXIT 3" "$RUN_EXIT" 3

# fixtures
pk::load_jsonl "$FIXD/jsonl-full.txt"; st=$?
eq "jsonl-full: status" "$st" 0
eq "jsonl-full: 499 rows" "$PK_N" 499
eq "jsonl-full: 12 sources" "$SRC_N" 12
eq "jsonl-full: first source" "${SRC_ID[0]}|${SRC_LABEL[0]}|${SRC_AVAIL[0]}|${SRC_ENABLED[0]}" 'apt|APT|1|1'
eq "jsonl-full: apt count/duration" "${SRC_COUNT[0]}|${SRC_DUR[0]}" '351|360'
eq "jsonl-full: RUN_EXIT" "$RUN_EXIT" 0
pk::load_jsonl "$FIXD/jsonl-adapter-error.txt"
eq "adapter-error: 473 rows (snap errored, rows untouched)" "$PK_N" 473
eq "adapter-error: RUN_EXIT" "$RUN_EXIT" 2
eq "adapter-error: snap error text" "${SRC_ERR[1]}" 'snap list: exit 1: error: cannot communicate with server: timeout'
pk::load_jsonl "$FIXD/jsonl-malformed.txt"; st=$?
eq "malformed: status 1" "$st" 1
eq "malformed: PK_ERR" "$PK_ERR" 'malformed line: this is not json'
eq "malformed: rows before the bad line kept" "$PK_N" 15
pk::load_jsonl "$FIXD/start-schema-2.txt"; st=$?
eq "schema 2: status 2" "$st" 2
eq "schema 2: PK_ERR" "$PK_ERR" 'pkgs schema 2, this TUI speaks 1'
pk::load_jsonl "$TMPD/does-not-exist"; st=$?
eq "unreadable file: status 1" "$st" 1
pk::load_envelope "$FIXD/envelope-full.json"; st=$?
eq "envelope-full: status" "$st" 0
eq "envelope-full: 499 rows" "$PK_N" 499
eq "envelope-full: generated_at" "$RUN_GENERATED" 2026-09-23T18:21:41+02:00
pk::load_envelope "$FIXD/envelope-empty.json"
eq "envelope-empty: 0 rows, 12 sources" "$PK_N/$SRC_N" 0/12

# ---------------------------------------------------------------- full field dump vs Python oracle
pk::load_jsonl "$FIXD/jsonl-full.txt"
{
  for ((i = 0; i < PK_N; i++)); do
    f=("${PK_NAME[i]}" "${PK_VER[i]}" "${PK_HASVER[i]}" "${PK_SRC[i]}" "${PK_SCOPE[i]}" "${PK_PATH[i]}" "${PK_BINS[i]}" "${PK_TS[i]}" "${PK_EPOCH[i]}" "${PK_BASIS[i]}" "${PK_REQ[i]}" "${PK_ORIGIN[i]}" "${PK_RM[i]}" "${PK_UP[i]}" "${PK_INFO[i]}" "${PK_EXTRA[i]}")
    s='' sep=''
    for x in "${f[@]}"; do x=${x//$'\n'/\\n}; s+="$sep$x"; sep=$'\t'; done
    printf '%s\n' "$s"
  done
} >"$TMPD/bash.dump"
"$ORACLE" dump >"$TMPD/oracle.dump" 2>"$TMPD/oracle.err"
if cmp -s "$TMPD/bash.dump" "$TMPD/oracle.dump"; then ok "all 16 fields x 499 rows identical to the Python oracle"
else bad "field dump differs from the oracle" "$(diff "$TMPD/bash.dump" "$TMPD/oracle.dump" | head -c 400)"; fi
n=0; for ((i = 0; i < PK_N; i++)); do [[ ${PK_LNAME[i]} == "${PK_NAME[i],,}" ]] || n+=1; done
eq "PK_LNAME is the lowered name for every row" "$n" 0

# ---------------------------------------------------------------- sort (sort.rs tests + goldens)
{ printf '%s\n' "$START"; printf '%s\n' '{"event":"source",'"$SRC_OK"',"packages":[{"name":"zoxide","source":"cargo","version":"0.9.9","installed_at":"1970-01-01T00:05:00+00:00"},{"name":"Ack","source":"apt","version":"3.7.0-1","installed_at":"1970-01-01T00:01:40+00:00"},{"name":"bat","source":"brew"},{"name":"fzf","source":"brew","version":"0.74.4","installed_at":"1970-01-01T00:03:20+00:00"}]}'; } >"$TMPD/srt.jsonl"
pk::load_jsonl "$TMPD/srt.jsonl"; eq "sort fixture: 4 rows" "$PK_N" 4
ord() { local out='' i; pk::sort "$1" "$2"; for i in "${PK_ORDER[@]}"; do out+="${PK_NAME[i]} "; done; REPLY=${out% }; }
ord name 0; eq "name ignores case" "$REPLY" 'Ack bat fzf zoxide'
ord name 1; eq "name reversed" "$REPLY" 'zoxide fzf bat Ack'
ord installed 0; eq "installed: newest first, nulls last" "$REPLY" 'zoxide fzf Ack bat'
ord installed 1; eq "installed reversed keeps nulls last" "$REPLY" 'Ack fzf zoxide bat'
ord source 0; eq "source then name" "$REPLY" 'Ack bat fzf zoxide'
ord version 0; eq "version numeric-aware, nulls last (0.9.9 < 0.74.4)" "$REPLY" 'zoxide fzf Ack bat'
ord version 1; eq "version reversed keeps nulls last" "$REPLY" 'Ack fzf zoxide bat'

vc() {  # a b -> -1/0/1 through a two-row load
  { printf '%s\n' "$START"; printf '{"event":"source",%s,"packages":[{"name":"a","source":"apt","version":"%s"},{"name":"b","source":"apt","version":"%s"}]}\n' "$SRC_OK" "$1" "$2"; } >"$TMPD/vc.jsonl"
  pk::load_jsonl "$TMPD/vc.jsonl"; pk::sort version 0
  local first=${PK_NAME[${PK_ORDER[0]}]}
  # equal versions keep a before b (stable); a<b gives a first; a>b gives b first
  pk::sort version 1; local rfirst=${PK_NAME[${PK_ORDER[0]}]}
  if [[ $first == a && $rfirst == b ]]; then REPLY=-1
  elif [[ $first == b && $rfirst == a ]]; then REPLY=1
  elif [[ $first == a && $rfirst == a ]]; then REPLY=0
  else REPLY="?$first$rfirst"; fi
}
for c in '1.9|1.10|-1' '1.10|1.9|1' '2.0|2.0|0' '1.0|1.0.1|-1' '1.2.3-1|1.2.3-2|-1' '007|7|0' '1.0a|1.0b|-1' 'v2|10|-1'; do
  IFS='|' read -r a b want <<<"$c"
  vc "$a" "$b"; eq "version_cmp $a vs $b" "$REPLY" "$want"
done

pk::load_jsonl "$FIXD/jsonl-full.txt"; pk::set_now '2026-09-23T18:30:00+02:00'
pk::sort name 0
names() { local out='' i k=${1:-12}; for i in "${PK_ORDER[@]:${2:-0}:k}"; do out+="${PK_NAME[i]}|"; done; REPLY=${out%|}; }
names 12; eq "name sort: first 12 (golden all.txt order)" "$REPLY" '@agentclientprotocol/claude-agent-acp|@kilocode/cli|@mariozechner/pi-coding-agent|@microsoft/inshellisense|@ollama/pi-web-search|@zed-industries/claude-code-acp|ack|adb|adduser|agent|agentwatch-tui|aider-chat'
names 12 $((PK_N - 12)); eq "name sort: last 12 (golden all_end.txt order)" "$REPLY" 'x11-utils|xclip|xfonts-cyrillic|xfonts-scalable|xmlstarlet|xvfb|yq|zed|zip|zlib1g|zoxide|zsh'
eq "PK_ORDER is a permutation (499 distinct)" "$(printf '%s\n' "${PK_ORDER[@]}" | sort -un | wc -l)" 499
for k in name version installed source; do
  for r in 0 1; do pk::sort $k $r; eq "sort $k rev=$r: permutation of 499" "$(printf '%s\n' "${PK_ORDER[@]}" | sort -un | wc -l)" 499; done
done
pk::sort installed 0
pk::epoch "${PK_TS[${PK_ORDER[0]}]}"; a=$REPLY
pk::epoch "${PK_TS[${PK_ORDER[1]}]}"; b=$REPLY
((a >= b)) && ok "installed newest-first on the fixture (first two)" || bad "installed order" "$a < $b"
n=0 prev=999999999999
for i in "${PK_ORDER[@]}"; do
  e=${PK_EPOCH[i]}
  [[ -z $e ]] && continue
  ((e > prev)) && n+=1
  prev=$e
done
eq "installed: epochs never increase across 499 rows" "$n" 0
pk::sort version 0
n=0; seen_null=0
for i in "${PK_ORDER[@]}"; do
  if ((PK_HASVER[i])); then ((seen_null)) && n+=1; else seen_null=1; fi
done
eq "version: every null sorts after every version" "$n" 0
pk::sort source 0
n=0 prev=''
for i in "${PK_ORDER[@]}"; do [[ -n $prev && ${PK_SRC[i]} < $prev ]] && n+=1; prev=${PK_SRC[i]}; done
eq "source: non-decreasing" "$n" 0

# ---------------------------------------------------------------- fuzzy ranks (fuzzy.rs tests)
{ printf '%s\n' "$START"; printf '{"event":"source",%s,"packages":[{"name":"%s","source":"apt","bins":["%s"]}]}\n' "$SRC_OK" ekphos x; } >"$TMPD/one.jsonl"
rk() {  # query name [bin] -> rank 0..3 or none, via a one-row load
  { printf '%s\n' "$START"; printf '{"event":"source",%s,"packages":[{"name":"%s","source":"apt","bins":[%s]}]}\n' "$SRC_OK" "$2" "${3:+\"$3\"}"; } >"$TMPD/rk.jsonl"
  pk::load_jsonl "$TMPD/rk.jsonl"; pk::sort name 0; pk::filter "$1" all
  if [[ -z ${1//[[:space:]]/} ]]; then REPLY=all; return; fi   # empty query = no filter (the app never ranks it)
  if ((PK_VIS_N == 0)); then REPLY=none; return; fi
  # classify by probing which rank bucket it landed in: compare against exact/prefix/substring globs
  local n=${PK_LNAME[0]} q=${1,,}
  q=${q#"${q%%[![:space:]]*}"}; q=${q%"${q##*[![:space:]]}"}
  if [[ $n == "$q" ]]; then REPLY=0; elif [[ $n == "$q"* ]]; then REPLY=1; elif [[ $n == *"$q"* ]]; then REPLY=2; else REPLY=3; fi
}
for c in 'ekphos|ekphos|0' 'EKPHOS|ekphos|0' 'ekp|ekphos|1' 'pho|ekphos|2' 'cmn|claude-monitor|3' 'eks|ekphos|3' \
  'xyz|ekphos|none' 'ekphoss|ekphos|none' '|ekphos|all' '  rg |rg|0'; do
  IFS='|' read -r q n want <<<"$c"
  rk "$q" "$n"; eq "rank [$q] against [$n]" "$REPLY" "$want"
done
pk::positions claude-monitor cmn; eq "positions cmn in claude-monitor" "$REPLY" '0 7 9'
pk::positions ekphos pho; eq "positions pho in ekphos" "$REPLY" '2 3 4'
pk::positions ekphos zzz && bad "positions: no match returns 1" || ok "positions: no match returns 1"
pk::positions CLAUDE-monitor CMN; eq "positions are case-insensitive" "$REPLY" '0 7 9'
pk::positions 'café-x' 'fé'; eq "positions count characters, not bytes" "$REPLY" '2 3'

fh() {  # query name bin -> "rank-field": name|bin:<hit>|none
  { printf '%s\n' "$START"; printf '{"event":"source",%s,"packages":[{"name":"%s","source":"apt","bins":["%s"]}]}\n' "$SRC_OK" "$2" "$3"; } >"$TMPD/fh.jsonl"
  pk::load_jsonl "$TMPD/fh.jsonl"; pk::sort name 0; pk::filter "$1" all
  if ((PK_VIS_N == 0)); then REPLY=none; elif [[ -n ${PK_HITBIN[0]+x} ]]; then REPLY="bin:${PK_HITBIN[0]}"; else REPLY=name; fi
}
fh rg ripgrep rg; eq "match_row: exact bin beats name subsequence" "$REPLY" bin:rg
fh rip ripgrep rg; eq "match_row: prefix on name, no bin hit" "$REPLY" name
fh zzz ripgrep rg; eq "match_row: no match" "$REPLY" none
fh glow glow glow; eq "name wins a tie" "$REPLY" name
fh RG ripgrep rg; eq "bin match is case-insensitive, hit bin text is the original" "$REPLY" bin:rg
fh gp ripgrep rgp; eq "bin subsequence" "$REPLY" bin:rgp

# ---------------------------------------------------------------- filter (goldens + oracle)
pk::load_jsonl "$FIXD/jsonl-full.txt"; pk::set_now '2026-09-23T18:30:00+02:00'; pk::sort name 0
pk::filter '' all; eq "empty query: all rows" "$PK_VIS_N" 499
eq "counts: all" "$PK_CNT_ALL" 499
eq "counts: recent (7d)" "$PK_CNT_RECENT" 33
pk::filter rg all
eq "filter rg: 54 matches (golden all_filter_rg.txt)" "$PK_VIS_N" 54
out=''; for i in "${PK_VIS[@]:0:12}"; do out+="${PK_NAME[i]}[${PK_HITBIN[i]-}]|"; done
eq "filter rg: first 12 with hit bins" "${out%|}" 'ripgrep[rg]|gdal-bin[rgb2pct.py]|grep[rgrep]|bootimage[cargo-bootimage]|dpkg-dev[dpkg-mergechangelogs]|findutils[xargs]|forgit[]|lvm2[vgmerge]|openssh-client[ssh-argv0]|org.freedesktop.Platform.GL.Debug.default[]|org.freedesktop.Platform.GL.default[]|org.freedesktop.Platform.openh264[]'
pk::filter '' recent
eq "recent view: 33 rows" "$PK_VIS_N" 33
pk::sort installed 0; pk::filter '' recent
out=''; for i in "${PK_VIS[@]:0:12}"; do out+="${PK_NAME[i]}|"; done
eq "recent view by installed: first 12 (golden recent.txt)" "${out%|}" 'markdown-tui-explorer|mdtui|core22|forgit|fzf|openjdk-21-jdk-headless|linux-tools-generic|libxml2-utils|gstreamer1.0-plugins-good|gstreamer1.0-plugins-base|libgstreamer-gl1.0-0|libgstreamer-plugins-base1.0-0'
pk::sort name 0

for q in rg a e git cargo xyz lib pk ZSH zq lib-x 'x ' ' g'; do
  pk::filter "$q" all
  got="${PK_VIS[*]}"
  want=$("$ORACLE" filter "${q#"${q%%[![:space:]]*}"}" 2>/dev/null)
  if [[ $q == 'x ' ]]; then want=$("$ORACLE" filter x); fi
  eq "oracle: filter [$q] same rows, same order ($PK_VIS_N)" "$got" "$want"
done

# typing narrows: every prefix of a query gives the same list as a cold filter
for word in ripgrep pkgconfig 'gst' libx; do
  bad_at=''
  pk::filter '' all
  q=''
  for ((k = 0; k < ${#word}; k++)); do
    q+=${word:k:1}
    pk::filter "$q" all; typed="${PK_VIS[*]}|${PK_HITBIN[*]}"
    _FSIG=''; pk::filter "$q" all; cold="${PK_VIS[*]}|${PK_HITBIN[*]}"
    [[ $typed == "$cold" ]] || { bad_at=$q; break; }
  done
  eq "typing '$word' char by char equals cold filters at every step" "$bad_at" ''
done
# backspacing: shorter query after a longer one
pk::filter '' all; pk::filter rg all; pk::filter r all; typed="${PK_VIS[*]}"; _FSIG=''; pk::filter r all
eq "backspace rg -> r equals a cold filter" "$typed" "${PK_VIS[*]}"

# source mask and counts
pk::filter '' all
all=$PK_CNT_ALL
SRC_ON[apt]=0; pk::filter '' all
eq "unchecking apt removes its 351 rows" "$PK_VIS_N" $((all - 351))
eq "counts follow the source mask: all" "$PK_CNT_ALL" $((all - 351))
SRC_ON[apt]=1; pk::filter '' all; eq "re-checking apt restores them" "$PK_VIS_N" "$all"
unset 'SRC_ON[apt]'
PK_WINDOW=86400; pk::filter '' recent; d1=$PK_VIS_N
PK_WINDOW=604800; pk::filter '' recent; d7=$PK_VIS_N
((d1 < d7)) && ok "window 1d < 7d ($d1 < $d7)" || bad "window 1d < 7d" "$d1 !< $d7"
PK_WINDOW=all; pk::filter '' recent; eq "window all: recent count = rows with a timestamp" "$PK_CNT_RECENT" "$(grep -c . <<<"$(for ((i = 0; i < PK_N; i++)); do [[ -n ${PK_EPOCH[i]} ]] && echo x; done)")"
PK_WINDOW=604800

# ---------------------------------------------------------------- cleanup
echo "SUMMARY pass=$PASS fail=$FAILN total=$((PASS + FAILN))"
rm -r "$TMPD"
((FAILN == 0))
