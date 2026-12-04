#!/usr/bin/env bash
# pkgs model layer (namespace pk::) for the pure-bash recreation of the pkgs Ratatui TUI.
# Source after core.sh. Bash 5.2 builtins only: no jq/sed/awk/sort/date, no $( ) and no
# pipes in any function called per keystroke or per row. Runs under LC_ALL=C (bytes).
#
# Ports of (read-only reference, {pkgs-root}/tui-rust/src):
#   model.rs (JSON contract, flat_value), pkgs.rs step(), app.rs on_start/on_source/on_end
#   and compute(), fuzzy.rs, sort.rs, timefmt.rs.
#
# Separators inside values: US=$'\x1f' (unit), RS=$'\x1e' (record).
#
# Deviation from the brief: PK_EXTRA entries are in SORTED key order (byte order), not JSON
# order. serde_json 1.0.154 is built without preserve_order here (Cargo.lock), so the Rust
# `Map` is a BTreeMap and ui.rs lists extra keys sorted (golden recent.txt:26:
# "features: – · profile: release · target: …").

shopt -s patsub_replacement
export LC_ALL=C

declare -g US=$'\x1f' RS=$'\x1e'
declare -g PK_NONE='–'             # flat_value placeholder: "–" (unicode glyphs), "-" under --ascii
declare -g PK_ERR=''               # set by load_*: "malformed line: …" / "pkgs schema N, this TUI speaks 1"

# ---- row data --------------------------------------------------------------------------
declare -gi PK_N=0
declare -ga PK_NAME=() PK_VER=() PK_HASVER=() PK_SRC=() PK_SCOPE=() PK_PATH=() PK_BINS=()
declare -ga PK_TS=() PK_EPOCH=() PK_BASIS=() PK_REQ=() PK_ORIGIN=() PK_RM=() PK_UP=()
declare -ga PK_INFO=() PK_EXTRA=() PK_ID=() PK_LNAME=() PK_LBINS=()
declare -ga _PK_ARRS=(PK_NAME PK_VER PK_HASVER PK_SRC PK_SCOPE PK_PATH PK_BINS PK_TS PK_EPOCH
  PK_BASIS PK_REQ PK_ORIGIN PK_RM PK_UP PK_INFO PK_EXTRA PK_ID PK_LNAME PK_LBINS _LBS)
declare -ga _LBS=()                # US + lowercased bins + US (empty when no bins): filter helper

# ---- sources (start-event order) ---------------------------------------------------------
declare -gi SRC_N=0
declare -ga SRC_ID=() SRC_LABEL=() SRC_AVAIL=() SRC_ENABLED=() SRC_COUNT=() SRC_DUR=() SRC_ERR=()
declare -ga SRC_STATE=() SRC_ROWS=() # additive: pending|done|error|unavailable|disabled|stale ; rows held
declare -gA _SRC_IX=() SRC_ON=() _REPORTED=()   # SRC_ON[id]=1 shown (missing = shown)
declare -g RUN_GENERATED='' RUN_EXIT='' RUN_ID=''

# ---- time ------------------------------------------------------------------------------------
printf -v PK_NOW '%(%s)T' -1
declare -g PK_WINDOW=604800        # recent window, seconds; empty or "all" = no limit

# pk::_civil ISO -> _y _mo _d _h _mi _s (decimal integers), status 1 when civil() would be None.
# Globs, not regexes: bash recompiles a regex on every `=~` (~23 us).
pk::_civil() {
  [[ $1 == [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][T\ ][0-9][0-9]:[0-9][0-9]* ]] || return 1
  _y=$((10#${1:0:4})) _mo=$((10#${1:5:2})) _d=$((10#${1:8:2}))
  _h=$((10#${1:11:2})) _mi=$((10#${1:14:2})) _s=0
  if [[ ${1:16:1} == : ]]; then
    [[ ${1:17:2} == [0-9][0-9] ]] || return 1
    _s=$((10#${1:17:2}))
  fi
  ((_mo >= 1 && _mo <= 12 && _d >= 1 && _d <= 31 && _h < 24 && _mi < 60 && _s < 61))
}

# pk::epoch ISO -> REPLY unix seconds, or '' when the stamp is not ISO 8601 with an offset.
pk::epoch() {
  local _y=0 _mo=0 _d=0 _h=0 _mi=0 _s=0 tail='' pre='' digits='' off=0 sign=1 y=0 era=0 yoe=0 mp=0 doy=0 doe=0
  REPLY=
  pk::_civil "$1" || return 1
  tail=${1:16}
  if [[ $tail == *[Zz] ]]; then
    off=0
  else
    pre=${tail%[+-]*}
    ((${#pre} == ${#tail})) && return 1
    [[ ${tail:${#pre}:1} == - ]] && sign=-1
    digits=${tail:${#pre}+1}
    digits=${digits//:/}
    [[ $digits == [0-9][0-9][0-9][0-9] ]] || return 1
    off=$((sign * (10#${digits:0:2} * 3600 + 10#${digits:2:2} * 60)))
  fi
  y=$_y
  ((_mo <= 2)) && y=$((y - 1))
  era=$(((y >= 0 ? y : y - 399) / 400))
  yoe=$((y - era * 400))
  mp=$(((_mo + 9) % 12))
  doy=$(((153 * mp + 2) / 5 + _d - 1))
  doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
  REPLY=$(((era * 146097 + doe - 719468) * 86400 + _h * 3600 + _mi * 60 + _s - off))
}

# pk::set_now ISO -> PK_NOW (epoch). Returns 1 and leaves PK_NOW unchanged on a bad stamp.
pk::set_now() {
  pk::epoch "$1" || return 1
  PK_NOW=$REPLY
}

declare -ga _PK_MON=(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

# pk::absolute TS -> "23 Sep 2026 10:44" (civil time as written); REPLY '' and status 1 if invalid.
pk::absolute() {
  local _y=0 _mo=0 _d=0 _h=0 _mi=0 _s=0
  REPLY=
  pk::_civil "$1" || return 1
  printf -v REPLY '%d %s %d %02d:%02d' "$_d" "${_PK_MON[_mo - 1]}" "$_y" "$_h" "$_mi"
}

# pk::absolute_short TS -> "23 Sep 10:44" (day right-aligned to 2).
pk::absolute_short() {
  local _y=0 _mo=0 _d=0 _h=0 _mi=0 _s=0
  REPLY=
  pk::_civil "$1" || return 1
  printf -v REPLY '%2d %s %02d:%02d' "$_d" "${_PK_MON[_mo - 1]}" "$_h" "$_mi"
}

# pk::relative EPOCH -> REPLY "now" "5m ago" "3h ago" "12d ago" "3mo ago" "1y ago" (uses PK_NOW).
pk::relative() {
  local age=$((PK_NOW - $1))
  if ((age < 60)); then REPLY=now
  elif ((age < 3600)); then REPLY="$((age / 60))m ago"
  elif ((age < 172800)); then REPLY="$((age / 3600))h ago"
  elif ((age < 5184000)); then REPLY="$((age / 86400))d ago"
  elif ((age < 31536000)); then REPLY="$((age / 2592000))mo ago"
  else REPLY="$((age / 31536000))y ago"
  fi
}

# pk::recency EPOCH -> REPLY 0 Day, 1 Week, 2 Month, 3 Older.
pk::recency() {
  local age=$((PK_NOW - $1))
  if ((age < 86400)); then REPLY=0
  elif ((age < 604800)); then REPLY=1
  elif ((age < 2592000)); then REPLY=2
  else REPLY=3
  fi
}

# pk::hhmm TS -> REPLY chars 11..15 of the raw stamp (the "● live 18:21" badge: ui.rs:272 shows
# data_stamp[11..16] = generated_at as written, not the clock).
pk::hhmm() { REPLY=${1:11:5}; }

# ---- JSON reader --------------------------------------------------------------------------
# Probes (bash 5.2.21): a substring of a 166 KB line costs ~260 us, one `[[ =~ ]]` costs ~23 us
# (regcomp every time), a copy of a 1.5 KB window ~5 us. So the line is split once, in C, on
# the double quote: P[2k] is the structural text before the k-th string and P[2k+1] is that
# string's raw content. The parser keeps only the current structural segment in _B (a few
# bytes) and takes strings from P by index. A string whose content ends in an odd run of
# backslashes was split at an escaped quote and is re-joined by pk::_str.
declare -g _B='' _V='' _K='' _T='' _TERM=''
declare -ga P=()
declare -gi PI=0 NP=0

pk::_init() {
  local IFS='"' -
  set -f
  P=($1)
  NP=${#P[@]}
  _B=${P[0]-}
  PI=1
}

pk::_ws() {
  while [[ $_B == [[:space:]]* ]]; do _B=${_B#?}; done
  return 0
}

# pk::_lit: a literal (null/true/false/number) at the start of _B -> _V, consumed from _B.
pk::_lit() {
  case $_B in
    null*) _V=null ;;
    true*) _V=true ;;
    false*) _V=false ;;
    [-0-9]*) _V=${_B%%[!-0-9.eE+]*}; [[ $_V == *[0-9]* ]] || return 1 ;;
    *) return 1 ;;
  esac
  _B=${_B:${#_V}}
}

# pk::_unescape RAW -> _V : JSON string escapes (surrogate pairs -> UTF-8, a lone surrogate ->
# U+FFFD as repair_surrogates does, \u0000 -> U+FFFD because bash cannot hold NUL).
pk::_unescape() {
  local s=$1 out='' pre='' e='' h='' cp=0 lo=0 n=0 u=''
  while [[ $s == *\\* ]]; do
    pre=${s%%\\*}
    out+=$pre
    s=${s:${#pre}+1}
    e=${s:0:1} n=1
    case $e in
      '"') out+='"' ;;
      '\') out+='\' ;;
      /) out+=/ ;;
      b) out+=$'\b' ;;
      f) out+=$'\f' ;;
      n) out+=$'\n' ;;
      r) out+=$'\r' ;;
      t) out+=$'\t' ;;
      u)
        h=${s:1:4}
        [[ $h =~ ^[0-9a-fA-F]{4}$ ]] || return 1
        cp=$((16#$h)) n=5
        if ((cp >= 0xD800 && cp < 0xDC00)); then
          if [[ ${s:5:2} == '\u' && ${s:7:4} =~ ^[dD][c-fC-F][0-9a-fA-F]{2}$ ]]; then
            lo=$((16#${s:7:4}))
            cp=$((0x10000 + ((cp - 0xD800) << 10) + lo - 0xDC00)) n=11
          else
            cp=0xFFFD
          fi
        elif ((cp >= 0xDC00 && cp < 0xE000 || cp == 0)); then
          cp=0xFFFD
        fi
        # Encode UTF-8 by hand: under LC_ALL=C bash's printf '\\u' emits the escape text literally.
        if ((cp < 0x80)); then
          printf -v u '\\%03o' "$cp"
        elif ((cp < 0x800)); then
          printf -v u '\\%03o\\%03o' $((0xC0 | cp >> 6)) $((0x80 | cp & 0x3F))
        elif ((cp < 0x10000)); then
          printf -v u '\\%03o\\%03o\\%03o' $((0xE0 | cp >> 12)) $((0x80 | cp >> 6 & 0x3F)) $((0x80 | cp & 0x3F))
        else
          printf -v u '\\%03o\\%03o\\%03o\\%03o' $((0xF0 | cp >> 18)) $((0x80 | cp >> 12 & 0x3F)) $((0x80 | cp >> 6 & 0x3F)) $((0x80 | cp & 0x3F))
        fi
        printf -v u "$u"
        out+=$u
        ;;
      *) return 1 ;;
    esac
    s=${s:n}
  done
  _V=$out$s
}

# pk::_str: the next token is a string (_B is empty). Reads it into _V, loads the following
# structural segment into _B.
pk::_str() {
  ((PI < NP)) || return 1
  local raw=${P[PI]-} t=''
  PI+=1
  if [[ $raw == *\\* ]]; then
    while [[ $raw == *\\ ]]; do
      t=${raw##*[!\\]}
      ((${#t} & 1)) || break
      ((PI < NP)) || return 1
      raw+='"'${P[PI]}
      PI+=1
    done
    pk::_unescape "$raw" || return 1
  else
    _V=$raw
  fi
  _B=${P[PI]-}
  PI+=1
}

# pk::_term: consume ',' or '}' (after a container value). _TERM gets it.
pk::_term() {
  pk::_ws
  case ${_B:0:1} in
    ,) _TERM=, ;;
    '}') _TERM='}' ;;
    *) return 1 ;;
  esac
  _B=${_B:1}
}

# pk::_pair: read `"key": value` inside an object. Sets _K, _T (s string, n null, b bool,
# N number, o/a container whose opening bracket is consumed), _V (scalar text), _TERM (the ','
# or '}' that followed a scalar; empty for containers).
pk::_pair() {
  local v='' c=''
  if [[ -n $_B ]]; then
    if [[ $_B == ' ' ]]; then
      _B=''
    else
      pk::_ws
      [[ -z $_B ]] || return 1
    fi
  fi
  ((PI < NP)) || return 1
  v=${P[PI]}
  if [[ $v == *\\* ]]; then
    pk::_str || return 1
    _K=$_V
  else
    _K=$v _B=${P[PI + 1]-}
    PI+=2
  fi
  _TERM=
  if [[ $_B == ': ' ]]; then                      # the common case: a string value follows
    ((PI < NP)) || return 1
    v=${P[PI]}
    if [[ $v == *\\* ]]; then
      _B=''
      pk::_str || return 1
    else
      _V=$v _B=${P[PI + 1]-}
      PI+=2
    fi
    _T=s
  else
    [[ $_B == *:* ]] || return 1
    _B=${_B#*:}
    pk::_ws
    if [[ -z $_B ]]; then
      pk::_str || return 1
      _T=s
    else
      case ${_B:0:1} in
        '{') _B=${_B:1} _T=o _V=; return 0 ;;
        '[') _B=${_B:1} _T=a _V=; return 0 ;;
        *)
          pk::_lit || return 1
          case $_V in null) _T=n _V= ;; true | false) _T=b ;; *) _T=N ;; esac
          ;;
      esac
    fi
  fi
  c=${_B:0:1}
  if [[ $c == [[:space:]] ]]; then pk::_ws; c=${_B:0:1}; fi
  case $c in
    , | '}') _TERM=$c; _B=${_B:1} ;;
  esac
  return 0
}

# pk::_key: `"key" :` -> _K
pk::_key() {
  pk::_ws
  [[ -z $_B ]] || return 1
  pk::_str || return 1
  _K=$_V
  pk::_ws
  [[ ${_B:0:1} == : ]] || return 1
  _B=${_B:1}
}

# pk::_flat: one value at _B -> _V, rendered as model.rs flat_value(value, PK_NONE).
pk::_flat() {
  pk::_ws
  if [[ -z $_B ]]; then
    pk::_str || return 1
    [[ -n $_V ]] || _V=$PK_NONE
    return 0
  fi
  case ${_B:0:1} in
    '{') _B=${_B:1}; pk::_obj_render f || return 1 ;;
    '[') _B=${_B:1}; pk::_arr_flat || return 1 ;;
    *)
      pk::_lit || return 1
      [[ $_V == null ]] && _V=$PK_NONE
      ;;
  esac
  return 0
}

# after '[': elements joined ", ", empty array -> none
pk::_arr_flat() {
  local out='' first=1
  pk::_ws
  if [[ ${_B:0:1} == ']' ]]; then _B=${_B:1}; _V=$PK_NONE; return 0; fi
  while :; do
    pk::_flat || return 1
    if ((first)); then out=$_V first=0; else out+=", $_V"; fi
    pk::_ws
    case ${_B:0:1} in
      ,) _B=${_B:1} ;;
      ']') _B=${_B:1}; break ;;
      *) return 1 ;;
    esac
  done
  _V=$out
}

# after '{': mode f -> "k=v, k=v" (sorted keys; serde Map is a BTreeMap), mode x -> "k US v RS ..."
pk::_obj_render() {
  local mode=$1 k='' v='' i=0 n=0 out='' sep=''
  local -a ks=() vs=()
  pk::_ws
  if [[ ${_B:0:1} == '}' ]]; then _B=${_B:1}; _V=''; return 0; fi
  while :; do
    pk::_key || return 1
    k=$_K
    pk::_flat || return 1
    v=$_V
    i=${#ks[@]}
    while ((i > 0)) && [[ $k < ${ks[i - 1]} ]]; do i=$((i - 1)); done
    if ((i > 0)) && [[ ${ks[i - 1]} == "$k" ]]; then
      vs[i - 1]=$v                                # duplicate key: the later value wins
    else
      ks=("${ks[@]:0:i}" "$k" "${ks[@]:i}")
      vs=("${vs[@]:0:i}" "$v" "${vs[@]:i}")
    fi
    pk::_ws
    case ${_B:0:1} in
      ,) _B=${_B:1} ;;
      '}') _B=${_B:1}; break ;;
      *) return 1 ;;
    esac
  done
  n=${#ks[@]}
  for ((i = 0; i < n; i++)); do
    if [[ $mode == f ]]; then
      out+="${sep}${ks[i]}=${vs[i]}" sep=', '
    else
      out+="${sep}${ks[i]}${US}${vs[i]}" sep=$RS
    fi
  done
  _V=$out
}

# after '[': array of strings -> _V joined with US
pk::_strarray() {
  local out='' first=1
  pk::_ws
  if [[ ${_B:0:1} == ']' ]]; then _B=${_B:1}; _V=''; return 0; fi
  while :; do
    pk::_ws
    [[ -z $_B ]] || return 1
    pk::_str || return 1
    if ((first)); then out=$_V first=0; else out+=$US$_V; fi
    pk::_ws
    case ${_B:0:1} in
      ,) _B=${_B:1} ;;
      ']') _B=${_B:1}; break ;;
      *) return 1 ;;
    esac
  done
  _V=$out
}

# skip a container whose opening bracket is consumed (_T is o or a)
pk::_skipc() {
  if [[ $_T == o ]]; then pk::_obj_render f; else pk::_arr_flat; fi
}

# after '[': elements are objects handled by HANDLER (called with '{' consumed)
pk::_objs() {
  local handler=$1
  pk::_ws
  if [[ ${_B:0:1} == ']' ]]; then _B=${_B:1}; return 0; fi
  while :; do
    pk::_ws
    [[ ${_B:0:1} == '{' ]] || return 1
    _B=${_B:1}
    "$handler" || return 1
    pk::_ws
    case ${_B:0:1} in
      ,) _B=${_B:1} ;;
      ']') _B=${_B:1}; return 0 ;;
      *) return 1 ;;
    esac
  done
}

# ---- package and source objects ---------------------------------------------------------------

# after '{': one package; appends row PK_N. Returns 1 when malformed (no name/source, bad shape).
pk::_pkg() {
  local name='' ver='' hasver=0 src='' scope='' path='' bins='' ts='' basis='' req=1 origin=''
  local rm='' up='' info='' extra='' iid='' hasname=0 hassrc=0 n=$PK_N t=''
  _c_rm='' _c_up='' _c_info=''
  pk::_ws
  if [[ ${_B:0:1} == '}' ]]; then return 1; fi
  while :; do
    pk::_pair || return 1
    t=$_T
    case $_K in
      name) [[ $_T == s ]] || return 1; name=$_V hasname=1 ;;
      version) [[ $_T == s ]] && { ver=$_V hasver=1; } ;;
      source) [[ $_T == s ]] || return 1; src=$_V hassrc=1 ;;
      scope) [[ $_T == s ]] && scope=$_V ;;
      path) [[ $_T == s ]] && path=$_V ;;
      installed_at) [[ $_T == s ]] && ts=$_V ;;
      installed_at_basis) [[ $_T == s ]] && basis=$_V ;;
      requested) [[ $_T == b && $_V == false ]] && req=0 ;;
      origin) [[ $_T == s ]] && origin=$_V ;;
      instance_id) [[ $_T == s ]] && iid=$_V ;;
      bins)
        if [[ $_T == a ]]; then pk::_strarray || return 1; bins=$_V
        elif [[ $_T != n ]]; then return 1; fi
        ;;
      commands)
        if [[ $_T == o ]]; then pk::_commands || return 1
        elif [[ $_T != n ]]; then return 1; fi
        ;;
      extra)
        if [[ $_T == o ]]; then pk::_obj_render x || return 1; extra=$_V
        elif [[ $_T != n ]]; then return 1; fi
        ;;
      *) [[ $_T == [oa] ]] && { pk::_skipc || return 1; } ;;
    esac
    [[ $t == [oa] ]] && { pk::_term || return 1; }
    case $_TERM in
      ,) ;;
      '}') break ;;
      *) return 1 ;;
    esac
  done
  ((hasname && hassrc)) || return 1
  PK_NAME[n]=$name PK_VER[n]=$ver PK_HASVER[n]=$hasver PK_SRC[n]=$src PK_SCOPE[n]=$scope
  PK_PATH[n]=$path PK_BINS[n]=$bins PK_TS[n]=$ts PK_BASIS[n]=$basis PK_REQ[n]=$req
  PK_ORIGIN[n]=$origin PK_RM[n]=${_c_rm} PK_UP[n]=${_c_up} PK_INFO[n]=${_c_info} PK_EXTRA[n]=$extra
  _c_rm='' _c_up='' _c_info=''
  if [[ -n $iid ]]; then
    PK_ID[n]=$iid
  else                                           # opaque key, as Package::key() builds it
    PK_ID[n]=$name$US$path$US${extra//$RS/,}
  fi
  PK_LNAME[n]=${name,,}
  PK_LBINS[n]=${bins,,}
  if [[ -n $bins ]]; then _LBS[n]=$US${bins,,}$US; else _LBS[n]=''; fi
  if [[ -n $ts ]]; then pk::epoch "$ts"; PK_EPOCH[n]=$REPLY; else PK_EPOCH[n]=''; fi
  PK_N=n+1
}
declare -g _c_rm='' _c_up='' _c_info=''

# after '{' (commands): remove / upgrade / info -> _c_rm _c_up _c_info
pk::_commands() {
  local t=''
  _c_rm='' _c_up='' _c_info=''
  pk::_ws
  if [[ ${_B:0:1} == '}' ]]; then _B=${_B:1}; return 0; fi
  while :; do
    pk::_pair || return 1
    t=$_T
    case $_K in
      remove) [[ $_T == s ]] && _c_rm=$_V ;;
      upgrade) [[ $_T == s ]] && _c_up=$_V ;;
      info) [[ $_T == s ]] && _c_info=$_V ;;
    esac
    [[ $t == [oa] ]] && { pk::_skipc || return 1; pk::_term || return 1; }
    case $_TERM in
      ,) ;;
      '}') return 0 ;;
      *) return 1 ;;
    esac
  done
}

# after '{': one source object -> _s_*
declare -g _s_id='' _s_label='' _s_avail=1 _s_en=1 _s_count='' _s_dur='' _s_err='' _s_haserr=0
pk::_source_obj() {
  local t=''
  _s_id='' _s_label='' _s_avail=1 _s_en=1 _s_count='' _s_dur='' _s_err='' _s_haserr=0
  pk::_ws
  if [[ ${_B:0:1} == '}' ]]; then _B=${_B:1}; return 0; fi
  while :; do
    pk::_pair || return 1
    t=$_T
    case $_K in
      id) [[ $_T == s ]] || return 1; _s_id=$_V ;;
      label) [[ $_T == s ]] && _s_label=$_V ;;
      available) [[ $_T == b && $_V == false ]] && _s_avail=0 ;;
      enabled) [[ $_T == b && $_V == false ]] && _s_en=0 ;;
      count) [[ $_T == N ]] && _s_count=$_V ;;
      duration_ms) [[ $_T == N ]] && _s_dur=$_V ;;
      error) [[ $_T == s ]] && { _s_err=$_V _s_haserr=1; } ;;
    esac
    [[ $t == [oa] ]] && { pk::_skipc || return 1; pk::_term || return 1; }
    case $_TERM in
      ,) ;;
      '}') return 0 ;;
      *) return 1 ;;
    esac
  done
}

# start-event source list entry
declare -ga _sl_id=() _sl_label=() _sl_avail=() _sl_en=() _sl_count=() _sl_dur=() _sl_err=() _sl_haserr=()
pk::_srcrow_start() {
  pk::_source_obj || return 1
  _sl_id+=("$_s_id") _sl_label+=("$_s_label") _sl_avail+=("$_s_avail") _sl_en+=("$_s_en")
  _sl_count+=("$_s_count") _sl_dur+=("$_s_dur") _sl_err+=("$_s_err") _sl_haserr+=("$_s_haserr")
}

# ---- run semantics (app.rs on_start / on_source / on_end, one complete run) --------------------

# pk::reset: forget everything loaded.
pk::reset() {
  local a=''
  for a in "${_PK_ARRS[@]}"; do unset "$a"; declare -ga "$a=()"; done
  PK_N=0 SRC_N=0 PK_ERR='' RUN_GENERATED='' RUN_EXIT='' RUN_ID=''
  SRC_ID=() SRC_LABEL=() SRC_AVAIL=() SRC_ENABLED=() SRC_COUNT=() SRC_DUR=() SRC_ERR=()
  SRC_STATE=() SRC_ROWS=()
  _SRC_IX=() _REPORTED=()
  PK_ORDER=()
  pk::_invalidate
}

declare -gi _GEN=0
pk::_invalidate() {
  _GEN+=1
  _NORD_OK=0 _VK_OK=0
  _FSIG='' _FQ='' _FC=()
  _SORT_CACHE=()
}

pk::_truncate() {
  local from=$1 a='' i=0
  for a in "${_PK_ARRS[@]}"; do
    for ((i = PK_N - 1; i >= from; i--)); do unset "$a[$i]"; done
  done
  PK_N=$from
}

# drop rows below $2 whose source is $1 (a source reported twice replaces its rows)
pk::_compact_one() {
  local -n arr=$1
  local i=0
  local -a tmp=()
  for i in "${_keep[@]}"; do tmp+=("${arr[i]-}"); done
  arr=("${tmp[@]}")
}
pk::_drop_source() {
  local id=$1 limit=$2 i=0 a=''
  local -a _keep=()
  for ((i = 0; i < PK_N; i++)); do
    if ((i >= limit)) || [[ ${PK_SRC[i]} != "$id" ]]; then _keep+=("$i"); fi
  done
  for a in "${_PK_ARRS[@]}"; do pk::_compact_one "$a"; done
  PK_N=${#_keep[@]}
}

pk::_src_index() {  # id -> REPLY index, appending an unknown source; status 0 if it existed
  local id=$1
  if [[ -n ${_SRC_IX[$id]+x} ]]; then REPLY=${_SRC_IX[$id]}; return 0; fi
  REPLY=$SRC_N
  _SRC_IX[$id]=$SRC_N
  SRC_ID[SRC_N]=$id SRC_LABEL[SRC_N]='' SRC_AVAIL[SRC_N]=1 SRC_ENABLED[SRC_N]=1 SRC_COUNT[SRC_N]=''
  SRC_DUR[SRC_N]='' SRC_ERR[SRC_N]='' SRC_STATE[SRC_N]=pending SRC_ROWS[SRC_N]=0
  SRC_N+=1
  return 1
}

# pk::_event LINE -> 0 ok, 1 malformed, 2 schema mismatch (PK_ERR set). Applies the event.
pk::_event() {
  local ev='' schema='' gen='' runid='' exit_='' i=0 row0=$PK_N t=''
  _sl_id=() _sl_label=() _sl_avail=() _sl_en=() _sl_count=() _sl_dur=() _sl_err=() _sl_haserr=()
  _s_id='' _s_label='' _s_avail=1 _s_en=1 _s_count='' _s_dur='' _s_err='' _s_haserr=0
  local s_id='' s_label='' s_avail=1 s_en=1 s_count='' s_dur='' s_err='' s_haserr=0 s_seen=0
  pk::_init "$1"
  pk::_ws
  [[ ${_B:0:1} == '{' ]] || return 1
  _B=${_B:1}
  pk::_ws
  if [[ ${_B:0:1} == '}' ]]; then return 1; fi
  while :; do
    pk::_pair || { pk::_truncate "$row0"; return 1; }
    t=$_T
    case $_K in
      event) [[ $_T == s ]] && ev=$_V ;;
      schema) [[ $_T == N ]] && schema=$_V ;;
      generated_at) [[ $_T == s ]] && gen=$_V ;;
      run_id) [[ $_T == s ]] && runid=$_V ;;
      exit) [[ $_T == N ]] && exit_=$_V ;;
      sources)
        if [[ $_T == a ]]; then pk::_objs pk::_srcrow_start || { pk::_truncate "$row0"; return 1; }
        elif [[ $_T != n ]]; then return 1; fi
        ;;
      source)
        if [[ $_T == o ]]; then
          pk::_source_obj || { pk::_truncate "$row0"; return 1; }
          s_id=$_s_id s_label=$_s_label s_avail=$_s_avail s_en=$_s_en s_count=$_s_count s_dur=$_s_dur
          s_err=$_s_err s_haserr=$_s_haserr s_seen=1
        elif [[ $_T != n ]]; then return 1; fi
        ;;
      packages)
        if [[ $_T == a ]]; then pk::_objs pk::_pkg || { pk::_truncate "$row0"; return 1; }
        elif [[ $_T != n ]]; then return 1; fi
        ;;
      *) [[ $_T == [oa] ]] && { pk::_skipc || { pk::_truncate "$row0"; return 1; }; } ;;
    esac
    [[ $t == [oa] ]] && { pk::_term || { pk::_truncate "$row0"; return 1; }; }
    case $_TERM in
      ,) ;;
      '}') break ;;
      *) pk::_truncate "$row0"; return 1 ;;
    esac
  done
  case $ev in
    start)
      pk::_truncate "$row0"
      if [[ ! $schema =~ ^[0-9]+$ ]]; then return 1; fi
      if [[ $schema != 1 ]]; then PK_ERR="pkgs schema $schema, this TUI speaks 1"; return 2; fi
      RUN_GENERATED=$gen RUN_ID=$runid
      SRC_N=0 SRC_ID=() SRC_LABEL=() SRC_AVAIL=() SRC_ENABLED=() SRC_COUNT=() SRC_DUR=() SRC_ERR=()
      SRC_STATE=() SRC_ROWS=() _SRC_IX=()
      for ((i = 0; i < ${#_sl_id[@]}; i++)); do
        pk::_src_index "${_sl_id[i]}"
        SRC_LABEL[REPLY]=${_sl_label[i]} SRC_AVAIL[REPLY]=${_sl_avail[i]} SRC_ENABLED[REPLY]=${_sl_en[i]}
        SRC_COUNT[REPLY]=${_sl_count[i]}
        if ((!_sl_avail[i])); then SRC_STATE[REPLY]=unavailable
        elif ((!_sl_en[i])); then SRC_STATE[REPLY]=disabled
        else SRC_STATE[REPLY]=pending; fi
      done
      ;;
    envelope)                                        # app.rs on_cache: rows kept, nothing is "live"
      if [[ ! $schema =~ ^[0-9]+$ ]]; then pk::_truncate "$row0"; return 1; fi
      if [[ $schema != 1 ]]; then pk::_truncate "$row0"; PK_ERR="pkgs schema $schema, this TUI speaks 1"; return 2; fi
      RUN_GENERATED=$gen RUN_ID=$runid
      for ((i = 0; i < ${#_sl_id[@]}; i++)); do
        pk::_src_index "${_sl_id[i]}"
        SRC_LABEL[REPLY]=${_sl_label[i]} SRC_AVAIL[REPLY]=${_sl_avail[i]} SRC_ENABLED[REPLY]=${_sl_en[i]}
        SRC_COUNT[REPLY]=${_sl_count[i]} SRC_DUR[REPLY]=${_sl_dur[i]} SRC_ERR[REPLY]=${_sl_err[i]}
        if ((!_sl_avail[i])); then SRC_STATE[REPLY]=unavailable
        elif ((!_sl_en[i])); then SRC_STATE[REPLY]=disabled
        elif ((_sl_haserr[i])); then SRC_STATE[REPLY]=error
        else SRC_STATE[REPLY]=stale; fi
      done
      ;;
    source)
      ((s_seen)) || { pk::_truncate "$row0"; return 1; }
      if ((s_haserr)); then
        pk::_truncate "$row0"                       # a failed source was not observed: keep what we had
      elif [[ -n ${_REPORTED[$s_id]+x} ]]; then
        pk::_drop_source "$s_id" "$row0"            # reported again: its new rows replace the old
      fi
      ((s_haserr)) || _REPORTED[$s_id]=1
      pk::_src_index "$s_id"
      i=$REPLY
      [[ -n $s_label ]] && SRC_LABEL[i]=$s_label
      SRC_AVAIL[i]=$s_avail SRC_ENABLED[i]=$s_en SRC_DUR[i]=$s_dur SRC_ERR[i]=$s_err
      [[ -n $s_count ]] && SRC_COUNT[i]=$s_count
      if ((!s_avail)); then SRC_STATE[i]=unavailable
      elif ((!s_en)); then SRC_STATE[i]=disabled
      elif ((s_haserr)); then SRC_STATE[i]=error
      else SRC_STATE[i]=done; fi
      ;;
    end)
      pk::_truncate "$row0"
      RUN_EXIT=${exit_:-0}
      for ((i = 0; i < SRC_N; i++)); do
        [[ ${SRC_STATE[i]} == pending ]] && SRC_STATE[i]=stale
      done
      ;;
    *) pk::_truncate "$row0" ;;                      # unknown event kind: ignored
  esac
  return 0
}

# pk::_recount: SRC_ROWS from the rows
pk::_recount() {
  local i=0 ix=0
  for ((i = 0; i < SRC_N; i++)); do SRC_ROWS[i]=0; done
  for ((i = 0; i < PK_N; i++)); do
    if [[ -n ${_SRC_IX[${PK_SRC[i]}]+x} ]]; then
      ix=${_SRC_IX[${PK_SRC[i]}]}
      SRC_ROWS[ix]=$((SRC_ROWS[ix] + 1))
    fi
  done
}

# pk::load_jsonl FILE: parse the whole --jsonl stream. Status 0 ok; 1 malformed line or unreadable
# file (rows so far are kept, as the TUI keeps what arrived); 2 schema mismatch. PK_ERR says why.
pk::load_jsonl() {
  local line='' st=0 clip=''
  pk::reset
  [[ -r $1 ]] || { PK_ERR="cannot read $1"; return 1; }
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == *[![:space:]]* ]] || continue
    pk::_event "$line"
    st=$?
    if ((st == 1)); then
      clip=${line:0:60}
      ((${#line} > 60)) && clip+='...'
      PK_ERR="malformed line: $clip"
      break
    elif ((st == 2)); then
      break
    fi
  done <"$1"
  pk::_recount
  pk::_invalidate
  return $st
}


# pk::load_envelope FILE: a `pkgs list --json` document (the cache path of app.rs on_cache).
# Same globals; every package is kept; sources get state "stale" (not confirmed by a live run).
pk::load_envelope() {
  local doc='' line='' sep='' st=0
  pk::reset
  [[ -r $1 ]] || { PK_ERR="cannot read $1"; return 1; }
  while IFS= read -r line || [[ -n $line ]]; do doc+="$sep$line" sep=' '; done <"$1"
  if [[ $doc != '{'* ]]; then PK_ERR="malformed line: ${doc:0:60}"; return 1; fi
  # An envelope is the start event and the packages in one object: reuse the event reader.
  pk::_event "{\"event\": \"envelope\", ${doc#*\{}"
  st=$?
  ((st == 1)) && PK_ERR="malformed line: ${doc:0:60}"
  pk::_recount
  pk::_invalidate
  return $st
}

# ---- sort (sort.rs) ------------------------------------------------------------------------------
declare -ga PK_ORDER=() _NORD=() _MA=() _MK=() _NK=() _VK=()
declare -gi _NORD_OK=0 _ORD_GEN=0 _VK_OK=0
declare -ga _SORT_CACHE=()

# pk::_msort [desc]: stable merge sort of the indices in _MA by the strings _MK[idx] (byte order).
pk::_msort() {
  local -i desc=${1:-0} n=${#_MA[@]} w=0 lo=0 mid=0 hi=0 i=0 j=0 k=0
  local a='' b=''
  local -a src=("${_MA[@]}") dst=()
  for ((w = 1; w < n; w *= 2)); do
    k=0
    for ((lo = 0; lo < n; lo += 2 * w)); do
      mid=$((lo + w)) hi=$((lo + 2 * w))
      ((mid > n)) && mid=$n
      ((hi > n)) && hi=$n
      i=$lo j=$mid
      if ((desc)); then
        while ((i < mid && j < hi)); do
          a=${src[i]} b=${src[j]}
          if [[ ${_MK[b]} > ${_MK[a]} ]]; then dst[k++]=$b; j+=1; else dst[k++]=$a; i+=1; fi
        done
      else
        while ((i < mid && j < hi)); do
          a=${src[i]} b=${src[j]}
          if [[ ${_MK[b]} < ${_MK[a]} ]]; then dst[k++]=$b; j+=1; else dst[k++]=$a; i+=1; fi
        done
      fi
      while ((i < mid)); do dst[k++]=${src[i]}; i+=1; done
      while ((j < hi)); do dst[k++]=${src[j]}; j+=1; done
    done
    src=("${dst[@]}")
  done
  _MA=("${src[@]}")
}

# name order: name_cmp (lowercase, then raw) then source. Key = lower US1 raw US1 source with
# \x01 below every printable byte, so a prefix sorts first exactly as Rust's str::cmp does.
pk::_name_order() {
  local i=0 n=$PK_N
  _NK=()
  for ((i = 0; i < n; i++)); do _NK[i]=${PK_LNAME[i]}$'\x01'${PK_NAME[i]}$'\x01'${PK_SRC[i]}; done
  _MK=("${_NK[@]}")
  _MA=()
  for ((i = 0; i < n; i++)); do _MA[i]=$i; done
  pk::_msort 0
  _NORD=("${_MA[@]}")
  _NORD_OK=1
}

# version_cmp key: digit runs -> \x03 + 4-digit length + digits (zeros stripped), text -> \x02 text \x01.
# Digits sort after text; a shorter piece list sorts first; "007" == "7" as in Rust.
pk::_vkey() {
  local s=$1 out='' run='' d='' z='' len=''
  while [[ -n $s ]]; do
    if [[ $s == [0-9]* ]]; then
      run=${s%%[!0-9]*}
      s=${s:${#run}}
      z=${run%%[!0]*}
      d=${run#"$z"}
      printf -v len '%04d' "${#d}"
      out+=$'\x03'$len$d
    else
      run=${s%%[0-9]*}
      s=${s:${#run}}
      out+=$'\x02'$run$'\x01'
    fi
  done
  REPLY=$out
}

# pk::sort KEY REV -> PK_ORDER. KEY name|installed|source|version; REV 0/1.
# Installed is newest-first when REV=0. Missing installed/version stay last in both directions;
# the name tie-break stays ascending.
pk::sort() {
  local key=${1:-name} rev=${2:-0}
  local -i n=$PK_N i=0 r=0 j=0 k=0
  local e='' p=''
  ((_NORD_OK)) || pk::_name_order
  _ORD_GEN+=1
  case $key in
    name)
      if ((!rev)); then
        PK_ORDER=("${_NORD[@]}")
      else
        local -a out=()
        i=$((n - 1))
        while ((i >= 0)); do
          j=$i
          while ((j > 0)) && [[ ${_NK[_NORD[j - 1]]} == "${_NK[_NORD[i]]}" ]]; do j=$((j - 1)); done
          for ((k = j; k <= i; k++)); do out+=("${_NORD[k]}"); done
          i=$((j - 1))
        done
        PK_ORDER=("${out[@]}")
      fi
      ;;
    installed)
      local -a S=()
      for ((r = 0; r < n; r++)); do
        i=${_NORD[r]}
        e=${PK_EPOCH[i]}
        if [[ -z $e ]]; then p=$((1 << 36))
        elif ((rev)); then p=$((e + (1 << 33)))
        else p=$(((1 << 34) - e))
        fi
        S[(p << 20) + r]=$i
      done
      PK_ORDER=("${S[@]}")
      ;;
    source)
      local -A rk=()
      local -a ids=()
      local id='' nid=0
      for ((r = 0; r < n; r++)); do
        id=${PK_SRC[r]}
        [[ -n ${rk[$id]+x} ]] && continue
        rk[$id]=0
        k=${#ids[@]}
        while ((k > 0)) && [[ $id < ${ids[k - 1]} ]]; do k=$((k - 1)); done
        ids=("${ids[@]:0:k}" "$id" "${ids[@]:k}")
      done
      nid=${#ids[@]}
      for ((k = 0; k < nid; k++)); do
        if ((rev)); then rk[${ids[k]}]=$((nid - 1 - k)); else rk[${ids[k]}]=$k; fi
      done
      local -a S=()
      for ((r = 0; r < n; r++)); do
        i=${_NORD[r]}
        S[(rk[${PK_SRC[i]}] << 20) + r]=$i
      done
      PK_ORDER=("${S[@]}")
      ;;
    version)
      if ((!_VK_OK)); then
        _VK=()
        for ((i = 0; i < n; i++)); do
          if ((PK_HASVER[i])); then pk::_vkey "${PK_VER[i]}"; _VK[i]=$REPLY; fi
        done
        _VK_OK=1
      fi
      local -a nulls=()
      _MK=()
      _MA=()
      for ((r = 0; r < n; r++)); do
        i=${_NORD[r]}
        if ((PK_HASVER[i])); then _MA+=("$i"); _MK[i]=${_VK[i]}; else nulls+=("$i"); fi
      done
      pk::_msort "$rev"
      PK_ORDER=("${_MA[@]}" "${nulls[@]}")
      ;;
    *) return 1 ;;
  esac
}

# ---- filter (fuzzy.rs match_row + app.rs compute) ---------------------------------------------------
declare -ga PK_VIS=() PK_HITBIN=() _BASE=() _FC=() _BN=() _BL=() _BI=() _BPOS=()
declare -g _ALLB=''   # every base row's _LBS joined: one test says whether any bin can match
declare -gi PK_VIS_N=0 PK_CNT_ALL=0 PK_CNT_RECENT=0 PK_TOTAL=0
declare -g _FSIG='' _FQ=''

# rows that pass the source mask and the view, in PK_ORDER order; counts as the header shows them
pk::_build_base() {
  local view=$1 i='' src='' e='' lo=''
  local -i rec=0 all=0 recn=0 np=0
  _BASE=() _BN=() _BL=() _BI=() _BPOS=() _ALLB=''
  if [[ -n $PK_WINDOW && $PK_WINDOW != all ]]; then lo=$((PK_NOW - PK_WINDOW)); fi
  for i in "${PK_ORDER[@]}"; do
    src=${PK_SRC[i]}
    [[ ${SRC_ON[$src]-1} == 1 ]] || continue
    all+=1
    e=${PK_EPOCH[i]}
    rec=0
    if [[ -n $e ]] && { [[ -z $lo ]] || ((e >= lo)); }; then rec=1; recn+=1; fi
    if [[ $view == recent ]]; then ((rec)) || continue; fi
    _BASE+=("$i")
    # position-ordered mirrors: the filter walks positions 0..n-1, so every lookup is a
    # sequential array read (bash arrays are linked lists: reading by row index is O(position))
    _BN[np]=${PK_LNAME[i]} _BL[np]=${_LBS[i]} _BI[np]=$i _BPOS[np]=$np
    _ALLB+=${_LBS[i]}
    np+=1
  done
  PK_CNT_ALL=$all PK_CNT_RECENT=$recn PK_TOTAL=${#_BASE[@]}
}

# bin text of the first bin that carries the match at bin rank $2 for query $3 in row $1
pk::_hit_bin() {
  local i=$1 rb=$2 q=$3 lb=${_LBS[$1]-} pre='' off=0 rest='' b=''
  case $rb in
    0) pre=${lb%%"$US$q$US"*}; off=${#pre}; PK_HITBIN[i]=${PK_BINS[i]:off:${#q}} ;;
    1) pre=${lb%%"$US$q"*}; off=${#pre}; rest=${PK_BINS[i]:off}; PK_HITBIN[i]=${rest%%"$US"*} ;;
    2)
      pre=${lb%%"$q"*}
      rest=${pre##*"$US"}
      off=$((${#pre} - ${#rest} - 1))
      rest=${PK_BINS[i]:off}
      PK_HITBIN[i]=${rest%%"$US"*}
      ;;
    *)                                                       # subsequence: first bin that matches
      local sub=${_SUBQ} bins=${PK_LBINS[i]-} orig=${PK_BINS[i]-}
      while :; do
        b=${bins%%"$US"*}
        if [[ $b == $sub ]]; then PK_HITBIN[i]=${orig:0:${#b}}; return; fi
        [[ $bins == *"$US"* ]] || return
        bins=${bins#*"$US"}
        orig=${orig#*"$US"}
      done
      ;;
  esac
}
declare -g _SUBQ=''

# pk::filter QUERY VIEW -> PK_VIS PK_VIS_N PK_HITBIN PK_CNT_ALL PK_CNT_RECENT PK_TOTAL
# VIEW all|recent. Uses PK_ORDER, SRC_ON, PK_WINDOW, PK_NOW. Rank buckets Exact<Prefix<Substring<
# Subsequence, each in PK_ORDER order. Typing a character narrows the previous candidate set
# (a longer query only ever matches a subset of the shorter one's rows).
pk::filter() {
  local q=$1 view=${2:-all} sig='' m='' k=''
  q=${q#"${q%%[![:space:]]*}"}
  q=${q%"${q##*[![:space:]]}"}
  q=${q,,}
  if ((${#PK_ORDER[@]} != PK_N)); then pk::sort name 0; fi
  m=''
  for k in "${!SRC_ON[@]}"; do m+="$k=${SRC_ON[$k]},"; done
  sig="$view|$PK_WINDOW|$PK_NOW|$_ORD_GEN|$_GEN|$m"
  if [[ $sig != "$_FSIG" ]]; then
    pk::_build_base "$view"
    _FSIG=$sig _FQ='' _FC=()
  fi
  PK_HITBIN=()
  if [[ -z $q ]]; then
    PK_VIS=("${_BASE[@]}")
    PK_VIS_N=${#PK_VIS[@]}
    _FQ='' _FC=()
    return 0
  fi
  local -a lst=() nc=() v0=() v1=() v2=() v3=()
  if [[ -n $_FQ && $q == "$_FQ"* ]]; then
    lst=("${_FC[@]}")
  else
    lst=("${_BPOS[@]}")
  fi
  local sub=${q//?/*\\&}
  sub=$sub'*'
  _SUBQ=$sub
  local p='' i='' lb='' rn=0 rb=0 rest='' b=''
  if [[ $_ALLB != *"$q"* && $_ALLB != $sub ]]; then
    # No bin of any row contains q, as a substring or across the joined bins as a subsequence, so
    # bins cannot decide any rank: rank by name alone (4-5 commands per row instead of ~10).
    for p in "${lst[@]}"; do
      i=${_BI[p]}
      case ${_BN[p]} in
        "$q") v0+=("$i") ;;
        "$q"*) v1+=("$i") ;;
        *"$q"*) v2+=("$i") ;;
        $sub) v3+=("$i") ;;
        *) continue ;;
      esac
      nc+=("$p")
    done
    lst=()
  fi
  # One `case` per rank decision: a compound command costs one dispatch, however many patterns
  # it tries; the earlier `((rn < k)) && [[ ... ]]` chains cost one dispatch per test.
  for p in "${lst[@]}"; do
    case ${_BN[p]} in
      "$q") rn=0 ;;
      "$q"*) rn=1 ;;
      *"$q"*) rn=2 ;;
      $sub) rn=3 ;;
      *) rn=4 ;;
    esac
    if ((rn)); then
      rb=4
      case ${_BL[p]} in
        '') ;;
        *"$US$q$US"*) rb=0 ;;
        *"$US$q"*) rb=1 ;;
        *"$q"*) rb=2 ;;
        *)
          if ((rn == 4)) && lb=${_BL[p]} && [[ $lb == $sub ]]; then   # cross-bin superset passed
            rest=${lb#"$US"}                                          # bash's [!x] glob misbehaves: loop bins
            while [[ -n $rest ]]; do
              b=${rest%%"$US"*}
              if [[ $b == $sub ]]; then rb=3; break; fi
              rest=${rest#*"$US"}
            done
          fi
          ;;
      esac
      if ((rb < rn)); then rn=$rb; pk::_hit_bin "${_BI[p]}" "$rb" "$q"; fi
    fi
    i=${_BI[p]}
    case $rn in
      0) v0+=("$i") ;;
      1) v1+=("$i") ;;
      2) v2+=("$i") ;;
      3) v3+=("$i") ;;
      *) continue ;;
    esac
    nc+=("$p")
  done
  _FQ=$q
  _FC=("${nc[@]}")
  PK_VIS=("${v0[@]}" "${v1[@]}" "${v2[@]}" "${v3[@]}")
  PK_VIS_N=${#PK_VIS[@]}
  return 0
}

# pk::positions TEXT QUERY -> REPLY "i j k" character indices of the match (substring run, else the
# greedy leftmost subsequence), '' and status 1 when it does not match. Characters, not bytes.
_CONT=$'[\x80-\xbf]'
_RE_CHAR=$'^[^\x80-\xbf][\x80-\xbf]*'
pk::positions() {
  local t=${1,,} q=${2,,} pre='' rest='' qc='' qr='' c='' base=0 out='' i=0 start=0 qlen=0 cs=''
  REPLY=
  q=${q#"${q%%[![:space:]]*}"}
  q=${q%"${q##*[![:space:]]}"}
  [[ -z $q ]] && return 1
  cs=${t//$_CONT/}
  qr=${q//$_CONT/}
  ((${#cs} < ${#qr})) && return 1
  if [[ $t == *"$q"* ]]; then
    pre=${t%%"$q"*}
    c=${pre//$_CONT/}
    start=${#c} qlen=${#qr}
    for ((i = start; i < start + qlen; i++)); do out+="$i "; done
    REPLY=${out% }
    return 0
  fi
  rest=$t qr=$q
  while [[ -n $qr ]]; do
    if [[ $qr == [![:ascii:]]* ]]; then
      [[ $qr =~ $_RE_CHAR ]]
      qc=${BASH_REMATCH[0]}
    else
      qc=${qr:0:1}
    fi
    qr=${qr:${#qc}}
    [[ $rest == *"$qc"* ]] || { REPLY=; return 1; }
    pre=${rest%%"$qc"*}
    c=${pre//$_CONT/}
    out+="$((base + ${#c})) "
    base=$((base + ${#c} + 1))
    rest=${rest:${#pre}+${#qc}}
  done
  REPLY=${out% }
}
