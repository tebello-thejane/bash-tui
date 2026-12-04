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
  TUI_SGRE[$REPLY]=$'\e['"$1"m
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

# ---- frame: draw lists ----------------------------------------------------
# Drawing is immediate mode, but tui::put only records the op. Each row keeps a
# key (the concatenated ops) and a list of op indices. At flush a row whose key
# equals last frame's key is skipped outright. Only changed rows are replayed
# into the cell buffer and diffed.

declare -ga TUI_KEY=() TUI_PKEY=() TUI_OIDX=() TUI_O=() TUI_OPQ=() TUI_ENC=()
declare -gi TUI_NO=0
declare -gA TUI_SGRE=()
TUI_RES=$'\x7f\x7f'                    # reserved style id: cell owned by an encoded op
declare -g TUI_RES_G='' TUI_RES_S=''

tui::resize() { # W H
  TUI_W=$1 TUI_H=$2
  printf -v TUI_BLANK_G '%*s' "$TUI_W" ''
  TUI_BLANK_G=${TUI_BLANK_G// /&$'\1\1\1'}
  local id pad; printf -v pad '%*s' "$TUI_W" ''
  for id in "${!TUI_REP[@]}"; do TUI_REP[$id]=${pad// /"$id"}; done
  TUI_RES_G=${pad// /$'\2\1\1\1'} TUI_RES_S=${pad// /"$TUI_RES"}
  TUI_OPQ=()
  tui::style 0; TUI_DEF=$REPLY
  TUI_FG=() TUI_FS=() TUI_PKEY=() TUI_BG=() TUI_BS=()   # force a full repaint
  TUI_CUR=''
  tui::clear
}

tui::clear() { TUI_KEY=() TUI_OIDX=() TUI_O=() TUI_ENC=() TUI_NO=0; }

# tui::put X Y TEXT [STYLE-ID]
tui::put() {
  (( $2 >= 0 && $2 < TUI_H )) || return 0
  local p=T$'\2'$1$'\2'${4:-$TUI_DEF}$'\2'${3//[$'\2\3']/}
  TUI_KEY[$2]+=$p$'\3'
  TUI_O[TUI_NO]=$p TUI_OIDX[$2]+=" $TUI_NO"
  TUI_NO+=1
}

# tui::put_cells X Y CELLS STYLES N — N pre-built 4-byte cells, 2N style bytes.
tui::put_cells() {
  (( $2 >= 0 && $2 < TUI_H )) || return 0
  local p=C$'\2'$1$'\2'$5$'\2'$3$'\2'$4
  TUI_KEY[$2]+=$p$'\3'
  TUI_O[TUI_NO]=$p TUI_OIDX[$2]+=" $TUI_NO"
  TUI_NO+=1
}

# _splice X N CELLS STYLES — write into the caller's locals g/st (dynamic scope).
# Keeps the wide-char invariant: a lead cell is always followed by a placeholder.
tui::_splice() {
  local -i x=$1 n=$2
  local c=$3 s=$4
  (( x >= TUI_W || n <= 0 )) && return
  if (( x < 0 )); then c=${c:(-x)*4} s=${s:(-x)*2}; n+=x; x=0; fi
  (( n <= 0 )) && return
  if (( x + n > TUI_W )); then
    n=TUI_W-x
    [[ ${c:n*4:4} == "$TUI_P" ]] && c=${c:0:(n-1)*4}$' \1\1\1'${c:n*4}   # split wide at right edge
    c=${c:0:n*4} s=${s:0:n*2}
  fi
  [[ ${c:0:4} == "$TUI_P" ]] && c=$' \1\1\1'${c:4}                        # split wide at left edge
  (( x > 0 )) && [[ ${g:x*4:4} == "$TUI_P" ]] && g=${g:0:(x-1)*4}$' \1\1\1'${g:x*4}
  (( x + n < TUI_W )) && [[ ${g:(x+n)*4:4} == "$TUI_P" ]] && g=${g:0:(x+n)*4}$' \1\1\1'${g:(x+n+1)*4}
  g=${g:0:x*4}$c${g:(x+n)*4}
  st=${st:0:x*2}$s${st:(x+n)*2}
}

# tui::put_encoded X Y N ENCODED — N width-1 cells already encoded as escape text
# (each cell = absolute SGR + glyph). Flush writes ENCODED as-is whenever the row
# changes, with no per-cell work. Ops later in the same row that overlap it are drawn on top.
tui::put_encoded() {
  (( $2 >= 0 && $2 < TUI_H )) || return 0
  local p=E$'\2'$1$'\2'$3
  TUI_KEY[$2]+=$p$'\2'$4$'\3'
  TUI_O[TUI_NO]=$p TUI_ENC[TUI_NO]=$4 TUI_OIDX[$2]+=" $TUI_NO"
  TUI_NO+=1
}

# _render_row Y — replay row Y's ops into TUI_BG/TUI_BS. Encoded ops become reserved
# cells (style id TUI_RES) and are listed in TUI_OPQ[Y].
tui::_render_row() {
  local -i y=$1 i
  local g=$TUI_BLANK_G st=${TUI_REP[$TUI_DEF]} p f1 f2 f3 IFS=' '
  TUI_OPQ[y]=''
  for i in ${TUI_OIDX[y]-}; do
    p=${TUI_O[i]}
    f1=${p:2}; f1=${f1%%$'\2'*}; p=${p:3+${#f1}}         # x
    f2=${p%%$'\2'*}; p=${p:${#f2}+1}                      # sid | n
    case ${TUI_O[i]:0:1} in
      T) tui::cells "$p"
         tui::_splice "$f1" "$REPLY_W" "$REPLY" "${TUI_REP[$f2]:0:REPLY_W*2}" ;;
      C) f3=${p%%$'\2'*}
         tui::_splice "$f1" "$f2" "$f3" "${p:${#f3}+1}" ;;
      E) tui::_splice "$f1" "$f2" "${TUI_RES_G:0:f2*4}" "${TUI_RES_S:0:f2*2}"
         TUI_OPQ[y]+=" $i" ;;
    esac
  done
  TUI_BG[y]=$g TUI_BS[y]=$st
}

# _emit A B — append cells A..B of the caller's g/st to the caller's out.
# Skips reserved cells, re-positioning the cursor after a gap.
tui::_emit() {
  local -i a=$1 n=$2-$1+1 k gap=1
  local seg line='' sid
  local -a ga sa
  seg=${g:a*4:n*4}; seg=${seg//????/&$'\3'}
  IFS=$'\3' ga=($seg)
  seg=${st:a*2:n*2}; seg=${seg//??/&$'\3'}
  IFS=$'\3' sa=($seg)
  for ((k = 0; k < n; k++)); do
    sid=${sa[k]}
    if [[ $sid == "$TUI_RES" ]]; then gap=1; continue; fi
    if (( gap )); then printf -v seg '\e[%d;%dH' $((r + 1)) $((a + k + 1)); line+=$seg; gap=0; fi
    [[ $sid == "$cur" ]] || { line+=${TUI_SGRE[$sid]}; cur=$sid; }
    line+=${ga[k]}
  done
  line=${line//$'\1'/}; out+=("$line"); TUI_LAST_BYTES+=${#line}
}

# ---- flush ----------------------------------------------------------------

tui::flush() {
  TUI_LAST_BYTES=0
  local -; set -f
  local -a out=(); local g st fg fs seg cur=$TUI_CUR p f1 f2 IFS=' '
  local -i r lo hi mid a b W=TUI_W i
  for ((r = 0; r < TUI_H; r++)); do
    if [[ ${TUI_KEY[r]-} == "${TUI_PKEY[r]-}" && -n ${TUI_FG[r]+x} ]]; then continue; fi
    tui::_render_row "$r"
    TUI_PKEY[r]=${TUI_KEY[r]-}
    g=${TUI_BG[r]} st=${TUI_BS[r]} fg=${TUI_FG[r]-} fs=${TUI_FS[r]-}
    if [[ $g != "$fg" || $st != "$fs" ]]; then
      if [[ -z $fg ]]; then
        a=0 b=W-1
      else
        lo=0 hi=W                                     # first differing cell
        while (( hi - lo > 1 )); do
          mid=(lo+hi)/2
          if [[ ${g:0:mid*4} == "${fg:0:mid*4}" && ${st:0:mid*2} == "${fs:0:mid*2}" ]]
          then lo=mid; else hi=mid; fi
        done
        a=lo
        lo=0 hi=W                                     # last differing cell
        while (( hi - lo > 1 )); do
          mid=(lo+hi)/2
          if [[ ${g:(W-mid)*4} == "${fg:(W-mid)*4}" && ${st:(W-mid)*2} == "${fs:(W-mid)*2}" ]]
          then lo=mid; else hi=mid; fi
        done
        b=W-1-lo
        (( a > 0 )) && [[ ${g:a*4:4} == "$TUI_P" ]] && a+=-1
        (( b < W-1 )) && [[ ${g:(b+1)*4:4} == "$TUI_P" ]] && b+=1
      fi
      tui::_emit "$a" "$b"
      TUI_FG[r]=$g TUI_FS[r]=$st
    fi
    for i in ${TUI_OPQ[r]-}; do                       # encoded ops: written whole
      p=${TUI_O[i]:2}; f1=${p%%$'\2'*}; f2=${p:${#f1}+1}
      printf -v seg '\e[%d;%dH' $((r + 1)) $((f1 + 1))
      out+=("$seg${TUI_ENC[i]}"); TUI_LAST_BYTES+=${#seg}+${#TUI_ENC[i]}
      cur=''
      # cells drawn over it later in the row (not reserved) must be re-emitted on top
      [[ ${st:f1*2:f2*2} == "${TUI_RES_S:0:f2*2}" ]] || tui::_emit "$f1" $((f1 + f2 - 1))
    done
  done
  TUI_CUR=$cur
  (( ${#out[@]} )) || return 0
  printf '%s' $'\e[?2026h' "${out[@]}" $'\e[?2026l' >&"$TUI_FD"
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
