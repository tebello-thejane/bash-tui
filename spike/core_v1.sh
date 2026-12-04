#!/usr/bin/env bash
# bash-tui core spike: byte-addressed row buffers, style interning, row diff,
# one write per frame. Source this file; requires bash >= 5.2 (patsub_replacement).
#
# Buffer format (LC_ALL=C, so every offset is a byte offset):
#   glyph row  TUI_BG[y]  4 bytes per cell: UTF-8 codepoint padded with \x01.
#                         A cell of four \x01 is the continuation placeholder
#                         that follows a wide character; it prints as nothing.
#   style row  TUI_BS[y]  2 ASCII bytes per cell: interned style id.
#   TUI_FG/TUI_FS hold what the terminal currently shows (front buffer).

if (( BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 2) )); then
  echo "bash-tui: bash >= 5.2 required (have $BASH_VERSION)" >&2
  return 1 2>/dev/null || exit 1
fi
shopt -s patsub_replacement checkwinsize
export LC_ALL=C

TUI_F=$'\1'
TUI_P=$'\1\1\1\1'                      # continuation placeholder cell
declare -gi TUI_W=0 TUI_H=0 TUI_NSTYLE=0 TUI_FD=1 TUI_LAST_BYTES=0
declare -ga TUI_BG=() TUI_BS=() TUI_FG=() TUI_FS=() TUI_IDCH=()
declare -gA TUI_SID=() TUI_SGR=() TUI_REP=()
declare -g TUI_BLANK_G='' TUI_CUR='' TUI_DEF=''

# Byte patterns (C locale) used to pad text into 4-byte cells.
TUI_PAT_ZW1=$'\xcc[\x80-\xbf]'                    # U+0300-033F combining
TUI_PAT_ZW2=$'\xcd[\x80-\xaf]'                    # U+0340-036F combining
TUI_PAT_ZW3=$'\xef\xb8[\x80-\x8f]'                # U+FE00-FE0F variation selectors
TUI_PAT_ZW4=$'\xe2\x80[\x8b-\x8f]'                # ZWSP ZWNJ ZWJ LRM RLM
TUI_PAT_A='[ -~]'                                 # printable ASCII
TUI_PAT_2=$'[\xc2-\xdf][\x80-\xbf]'
TUI_PAT_3=$'[\xe0-\xef][\x80-\xbf][\x80-\xbf]'
TUI_PAT_W3=$'[\xe3-\xe9\xeb\xec][\x80-\xbf][\x80-\xbf]\x01'   # CJK, kana, Hangul (approx.)
TUI_PAT_W3F=$'\xef[\xbc\xbd][\x80-\xbf]\x01'                  # fullwidth forms (approx.)
TUI_PAT_W4=$'\xf0[\x9f\xa0-\xbf][\x80-\xbf][\x80-\xbf]'       # emoji, CJK ext B+ (approx.)

# ---- styles ---------------------------------------------------------------

for ((_i = 0x21; _i <= 0x7e; _i++)); do printf -v _h '%x' "$_i"; printf -v "TUI_IDCH[_i-0x21]" "\\x$_h"; done
unset _i _h

# tui::style SGR-PARAMS -> REPLY = 2-byte style id. Params are absolute ("0;1;38;2;r;g;b").
tui::style() {
  REPLY=${TUI_SID[$1]-}
  [[ -n $REPLY ]] && return
  REPLY=${TUI_IDCH[TUI_NSTYLE/94]}${TUI_IDCH[TUI_NSTYLE%94]}
  TUI_NSTYLE+=1
  TUI_SID[$1]=$REPLY
  TUI_SGR[$REPLY]=$1
  local pad; printf -v pad '%*s' "$TUI_W" ''
  TUI_REP[$REPLY]=${pad// /"$REPLY"}
}

# tui::rgb FR FG FB [BR BG BB] [ATTRS] -> REPLY style id
tui::rgb() {
  local p="0${7:+;$7};38;2;$1;$2;$3"
  [[ -n ${4-} ]] && p+=";48;2;$4;$5;$6"
  tui::style "$p"
}

# ---- text -> cells --------------------------------------------------------

# tui::cells TEXT -> REPLY (4-byte cells), REPLY_W (width in columns)
tui::cells() {
  local t=${1//[[:cntrl:]]/}
  if [[ $t == *[$'\x80'-$'\xff']* ]]; then
    t=${t//$TUI_PAT_ZW1/}; t=${t//$TUI_PAT_ZW2/}; t=${t//$TUI_PAT_ZW3/}; t=${t//$TUI_PAT_ZW4/}
    t=${t//$TUI_PAT_A/&$'\1\1\1'}
    t=${t//$TUI_PAT_2/&$'\1\1'}
    t=${t//$TUI_PAT_3/&$'\1'}
    t=${t//$TUI_PAT_W3/&$'\1\1\1\1'}
    t=${t//$TUI_PAT_W3F/&$'\1\1\1\1'}
    t=${t//$TUI_PAT_W4/&$'\1\1\1\1'}
    if (( ${#t} % 4 )); then           # invalid UTF-8: keep ASCII only
      t=${1//[^ -~]/}; t=${t//?/&$'\1\1\1'}
    fi
  else
    t=${t//?/&$'\1\1\1'}
  fi
  REPLY=$t
  REPLY_W=$(( ${#t} / 4 ))
}

# ---- buffer ---------------------------------------------------------------

tui::resize() { # W H
  TUI_W=$1 TUI_H=$2
  printf -v TUI_BLANK_G '%*s' "$TUI_W" ''
  TUI_BLANK_G=${TUI_BLANK_G// /&$'\1\1\1'}
  local id pad; printf -v pad '%*s' "$TUI_W" ''
  for id in "${!TUI_REP[@]}"; do TUI_REP[$id]=${pad// /"$id"}; done
  tui::style 0; TUI_DEF=$REPLY
  TUI_FG=() TUI_FS=()                  # force a full repaint
  TUI_CUR=''
  tui::clear
}

tui::clear() {
  local -i y
  local s=${TUI_REP[$TUI_DEF]}
  for ((y = 0; y < TUI_H; y++)); do TUI_BG[y]=$TUI_BLANK_G TUI_BS[y]=$s; done
}

# tui::put_cells X Y CELLS STYLES N — write N pre-built cells (styles: 2N bytes).
# Keeps the wide-char invariant: a lead cell is always followed by a placeholder.
tui::put_cells() {
  local -i x=$1 y=$2 n=$5
  local c=$3 s=$4
  (( y < 0 || y >= TUI_H || x >= TUI_W || n <= 0 )) && return
  if (( x < 0 )); then c=${c:(-x)*4} s=${s:(-x)*2}; n+=x; x=0; fi
  (( n <= 0 )) && return
  if (( x + n > TUI_W )); then
    n=TUI_W-x
    [[ ${c:n*4:4} == "$TUI_P" ]] && c=${c:0:(n-1)*4}$' \1\1\1'${c:n*4}   # split wide at right edge
    c=${c:0:n*4} s=${s:0:n*2}
  fi
  [[ ${c:0:4} == "$TUI_P" ]] && c=$' \1\1\1'${c:4}                        # split wide at left edge
  local g=${TUI_BG[y]} st=${TUI_BS[y]}
  # overwriting the right half of an existing wide char orphans its lead
  (( x > 0 )) && [[ ${g:x*4:4} == "$TUI_P" ]] && g=${g:0:(x-1)*4}$' \1\1\1'${g:x*4}
  # overwriting the left half orphans its placeholder
  (( x + n < TUI_W )) && [[ ${g:(x+n)*4:4} == "$TUI_P" ]] && g=${g:0:(x+n)*4}$' \1\1\1'${g:(x+n+1)*4}
  TUI_BG[y]=${g:0:x*4}$c${g:(x+n)*4}
  TUI_BS[y]=${st:0:x*2}$s${st:(x+n)*2}
}

# tui::put X Y TEXT [STYLE-ID]
tui::put() {
  tui::cells "$3"
  local sid=${4:-$TUI_DEF}
  tui::put_cells "$1" "$2" "$REPLY" "${TUI_REP[$sid]:0:REPLY_W*2}" "$REPLY_W"
}

# ---- flush ----------------------------------------------------------------

tui::flush() {
  local out='' g s fg fs seg sid rep
  local -i r lo hi mid a b k m lim step W=TUI_W
  for ((r = 0; r < TUI_H; r++)); do
    g=${TUI_BG[r]} s=${TUI_BS[r]} fg=${TUI_FG[r]-} fs=${TUI_FS[r]-}
    [[ $g == "$fg" && $s == "$fs" ]] && continue
    if [[ -z $fg ]]; then
      a=0 b=W-1
    else
      lo=0 hi=W                                       # first differing cell
      while (( hi - lo > 1 )); do
        mid=(lo+hi)/2
        if [[ ${g:0:mid*4} == "${fg:0:mid*4}" && ${s:0:mid*2} == "${fs:0:mid*2}" ]]
        then lo=mid; else hi=mid; fi
      done
      a=lo
      lo=0 hi=W                                       # last differing cell
      while (( hi - lo > 1 )); do
        mid=(lo+hi)/2
        if [[ ${g:(W-mid)*4} == "${fg:(W-mid)*4}" && ${s:(W-mid)*2} == "${fs:(W-mid)*2}" ]]
        then lo=mid; else hi=mid; fi
      done
      b=W-1-lo
      (( a > 0 )) && [[ ${g:a*4:4} == "$TUI_P" ]] && a+=-1
      (( b < W-1 )) && [[ ${g:(b+1)*4:4} == "$TUI_P" ]] && b+=1
    fi
    printf -v seg '\e[%d;%dH' $((r + 1)) $((a + 1))
    out+=$seg
    k=a
    while (( k <= b )); do
      sid=${s:k*2:2} rep=${TUI_REP[$sid]}
      m=1 lim=b-k+1
      while (( m < lim )); do                         # gallop over the style run
        step=m; (( m + step > lim )) && step=lim-m
        if [[ ${s:(k+m)*2:step*2} == "${rep:0:step*2}" ]]; then m+=step; continue; fi
        lo=0 hi=step
        while (( hi - lo > 1 )); do
          mid=(lo+hi)/2
          if [[ ${s:(k+m)*2:mid*2} == "${rep:0:mid*2}" ]]; then lo=mid; else hi=mid; fi
        done
        m+=lo
        break
      done
      [[ $sid != "$TUI_CUR" ]] && { out+=$'\e['"${TUI_SGR[$sid]}m"; TUI_CUR=$sid; }
      seg=${g:k*4:m*4}
      out+=${seg//$'\1'/}
      k+=m
    done
  done
  TUI_FG=("${TUI_BG[@]}") TUI_FS=("${TUI_BS[@]}")
  TUI_LAST_BYTES=${#out}
  [[ -z $out ]] && return
  printf '%s' $'\e[?2026h'"$out"$'\e[?2026l' >&"$TUI_FD"
}

# ---- terminal -------------------------------------------------------------

tui::init() {
  TUI_STTY=$(stty -g)                  # once, at start: not in the hot path
  stty -echo -icanon
  printf '\e[?1049h\e[?25l\e[?7l\e[2J' >&"$TUI_FD"
  trap tui::restore EXIT
  trap 'exit 130' INT TERM
  trap 'TUI_RESIZED=1' WINCH
  (:;:)
  tui::resize "$COLUMNS" "$LINES"
}

tui::restore() {
  printf '\e[0m\e[?7h\e[?25h\e[?1049l' >&"$TUI_FD"
  [[ -n ${TUI_STTY-} ]] && stty "$TUI_STTY"
}

# tui::poll_resize — call once per frame; resizes the buffer after SIGWINCH.
tui::poll_resize() {
  (( TUI_RESIZED )) || return 1
  TUI_RESIZED=0
  (:;:)
  printf '\e[0m\e[2J' >&"$TUI_FD"
  tui::resize "$COLUMNS" "$LINES"
}
declare -gi TUI_RESIZED=0

# tui::dump — buffer as plain text rows (headless tests).
tui::dump() {
  local -i y
  for ((y = 0; y < TUI_H; y++)); do printf '%s\n' "${TUI_BG[y]//$'\1'/}"; done
}
