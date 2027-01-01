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
declare -gA TUI_SID=() TUI_SGR=() TUI_REP=() TUI_CC=() TUI_CW=()   # TUI_CC/CW: text->cells cache for T ops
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

# tui::put X Y TEXT [STYLE-ID] — an empty TEXT draws nothing (it cannot be a cache key at flush)
tui::put() {
  (( $2 >= 0 && $2 < TUI_H )) || return 0
  local p=${3//[$'\2\3']/}
  [[ -n $p ]] || return 0
  p=T$'\2'$1$'\2'${4:-$TUI_DEF}$'\2'$p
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
  # fast path: inside the row, no wide character cut at either edge
  if (( x >= 0 && n > 0 && x + n <= TUI_W )) && [[ ${3:0:4} != "$TUI_P" && ${g:x*4:4} != "$TUI_P" && ${g:(x+n)*4:4} != "$TUI_P" ]]; then
    g=${g:0:x*4}$3${g:(x+n)*4} st=${st:0:x*2}$4${st:(x+n)*2}; return
  fi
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
      T) if [[ -n ${TUI_CW[$p]-} ]]; then REPLY=${TUI_CC[$p]} REPLY_W=${TUI_CW[$p]}
         else tui::cells "$p"; (( ${#TUI_CW[@]} > 2000 )) && TUI_CC=() TUI_CW=(); TUI_CC[$p]=$REPLY TUI_CW[$p]=$REPLY_W; fi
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
# Works in style runs: one SGR and one glyph slice per run, not per cell.
# Skips reserved cells, re-positioning the cursor after a gap.
tui::_emit() {
  local -i k=$1 b=$2 j gap=1
  local seg line='' sid
  while (( k <= b )); do
    sid=${st:k*2:2}
    if [[ $sid == "$TUI_RES" ]]; then gap=1; k+=1; continue; fi
    j=k+1
    while (( j <= b )) && [[ ${st:j*2:2} == "$sid" ]]; do j+=1; done
    if (( gap )); then printf -v seg '\e[%d;%dH' $((r + 1)) $((k + 1)); line+=$seg; gap=0; fi
    [[ $sid == "$cur" ]] || { line+=${TUI_SGRE[$sid]}; cur=$sid; }
    line+=${g:k*4:(j-k)*4}
    k=j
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
  # terminal cursor: re-place it after any drawing (drawing moves it), hide when unset
  if [[ -n $TUI_CURSOR ]]; then
    if (( ${#out[@]} )) || [[ $TUI_CURSOR != "$TUI_CURSOR_P" ]]; then
      p=${TUI_CURSOR% *}; f1=${TUI_CURSOR#* }
      printf -v seg '\e[%d;%dH\e[?25h' $((f1 + 1)) $((p + 1)); out+=("$seg")
    fi
  elif [[ -n $TUI_CURSOR_P ]]; then
    out+=($'\e[?25l')
  fi
  TUI_CURSOR_P=$TUI_CURSOR
  (( ${#out[@]} )) || return 0
  printf '%s' $'\e[?2026h' "${out[@]}" $'\e[?2026l' >&"$TUI_FD"
}
declare -g TUI_CURSOR='' TUI_CURSOR_P=''   # "X Y" shows the terminal cursor there after the frame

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

# ============================================================================
# Components added for the pkgs-tui spike (04 December 2026)
# ============================================================================

# ---- structured styles ------------------------------------------------------
# tui::sty FG BG [ATTR] -> REPLY style id. FG/BG: '' = terminal default,
# 'r;g;b' = truecolor, or a bare SGR colour code (31, 94, 41 ...).
# ATTR bits: 1 bold, 2 dim, 4 italic, 8 underline, 16 reverse.
declare -gA TUI_SFG=() TUI_SBG=() TUI_SAT=() TUI_PATCHED=()
tui::sty() {
  local fg=$1 bg=$2 p=0
  local -i a=${3:-0}
  (( a & 1 )) && p+=';1'; (( a & 2 )) && p+=';2'; (( a & 4 )) && p+=';3'
  (( a & 8 )) && p+=';4'; (( a & 16 )) && p+=';7'
  if [[ $fg == *';'* ]]; then p+=";38;2;$fg"; elif [[ -n $fg ]]; then p+=";$fg"; fi
  if [[ $bg == *';'* ]]; then p+=";48;2;$bg"; elif [[ -n $bg ]]; then p+=";$bg"; fi
  tui::style "$p"
  TUI_SFG[$REPLY]=$fg TUI_SBG[$REPLY]=$bg TUI_SAT[$REPLY]=$a
}

# tui::patch BASE OVER -> REPLY: OVER's colours where it sets them, attributes ORed
# (Ratatui's Style::patch). Cached per pair.
tui::patch() {
  REPLY=${TUI_PATCHED[$1$2]-}
  [[ -n $REPLY ]] && return
  local fg=${TUI_SFG[$2]-} bg=${TUI_SBG[$2]-}
  [[ -z $fg ]] && fg=${TUI_SFG[$1]-}
  [[ -z $bg ]] && bg=${TUI_SBG[$1]-}
  tui::sty "$fg" "$bg" $(( ${TUI_SAT[$1]:-0} | ${TUI_SAT[$2]:-0} ))
  TUI_PATCHED[$1$2]=$REPLY
}

# tui::_rep SID N -> REPLY: the style id repeated N times
tui::_rep() {
  REPLY=${TUI_REP[$1]:-$1}
  while (( ${#REPLY} < $2 * 2 )); do REPLY+=$REPLY; done
  REPLY=${REPLY:0:$2*2}
}

# ---- lines: styled text built span by span, then fitted and placed ----------
# The current line lives in TUI_LC (cells), TUI_LS (style ids), TUI_LW (width).
declare -g TUI_LC='' TUI_LS='' TUI_ELLC=$'\xe2\x80\xa6\x01'
declare -gi TUI_LW=0 TUI_ELLW=1

tui::ln() { TUI_LC='' TUI_LS='' TUI_LW=0; }            # start an empty line

tui::ln_add() { # TEXT [SID] — append a span
  [[ -n $1 ]] || return 0
  tui::cells "$1"
  local c=$REPLY
  local -i n=REPLY_W
  tui::_rep "${2:-$TUI_DEF}" "$n"
  TUI_LC+=$c TUI_LS+=$REPLY TUI_LW+=n
}

tui::ln_pad() { # N [SID] — append N spaces
  local -i n=$1
  (( n > 0 )) || return 0
  local c=$TUI_BLANK_G
  while (( ${#c} < n * 4 )); do c+=$c; done
  tui::_rep "${2:-$TUI_DEF}" "$n"
  TUI_LC+=${c:0:n*4} TUI_LS+=$REPLY TUI_LW+=n
}

# tui::ln_fit W [PAD-SID] [FROM] — the line from column FROM (default 0, the whole
# line) becomes exactly W columns: cut on the right with the ellipsis (TUI_ELLC,
# TUI_ELLW columns, in PAD-SID), or padded with spaces in PAD-SID. FROM lets one
# line hold several fitted cells: note TUI_LW before adding a cell's spans.
tui::ln_fit() {
  local -i w=$1 keep f=${3:-0}
  local pad=${2:-$TUI_DEF}
  w+=f
  if (( TUI_LW > w )); then
    keep=w-TUI_ELLW; (( keep < f )) && keep=f
    [[ ${TUI_LC:keep*4:4} == "$TUI_P" ]] && keep+=-1     # a wide char that does not fit
    TUI_LC=${TUI_LC:0:keep*4} TUI_LS=${TUI_LS:0:keep*2} TUI_LW=keep
    if (( w - f >= TUI_ELLW )); then
      tui::_rep "$pad" "$TUI_ELLW"
      TUI_LC+=$TUI_ELLC TUI_LS+=$REPLY TUI_LW+=TUI_ELLW
    fi
  fi
  (( TUI_LW < w )) && tui::ln_pad $((w - TUI_LW)) "$pad"
  return 0
}

# tui::ln_add_left TEXT W [SID] — append TEXT cut on the left to at most W columns,
# the ellipsis in front (text.rs truncate_left).
tui::ln_add_left() {
  tui::cells "$1"
  local c=$REPLY
  local -i n=REPLY_W w=$2 room start
  if (( n > w )); then
    room=w-TUI_ELLW; (( room < 0 )) && room=0
    start=n-room
    [[ ${c:start*4:4} == "$TUI_P" ]] && start+=1
    c=$TUI_ELLC${c:start*4}; n=TUI_ELLW+n-start
  fi
  tui::_rep "${3:-$TUI_DEF}" "$n"
  TUI_LC+=$c TUI_LS+=$REPLY TUI_LW+=n
}

# tui::ln_patch SID — patch every cell's style with SID (a selection bar).
tui::ln_patch() {
  local -; set -f
  local s=${TUI_LS//??/&$'\3'} o='' id IFS=$'\3'
  local -a a=($s)
  for id in "${a[@]}"; do tui::patch "$id" "$1"; o+=$REPLY; done
  TUI_LS=$o
}

# tui::ln_put X Y [MAXW] — draw the line, clipped to MAXW columns (no ellipsis).
tui::ln_put() {
  local c=$TUI_LC s=$TUI_LS
  local -i n=TUI_LW m=${3:--1}
  if (( m >= 0 && n > m )); then
    c=${c:0:m*4} s=${s:0:m*2} n=m
    (( m > 0 )) && [[ ${TUI_LC:m*4:4} == "$TUI_P" ]] && c=${c:0:(m-1)*4}$' \1\1\1'
  fi
  (( n > 0 )) && tui::put_cells "$1" "$2" "$c" "$s" "$n"
  return 0
}

# ---- layout: integer greedy solver (D2) -------------------------------------
# tui::split N C... -> TUI_SPLIT=(off0 len0 off1 len1 ...) along an axis of N cells.
# Constraints: L<n> length, P<n> percent of N, M<n> at least n (takes the rest,
# shared evenly between several M). Leftover with no M goes to the last item.
# Over-constrained: M items shrink first, then L/P items from the last one.
tui::split() {
  local -i N=$1 i k fixed=0 nm=0 rest off=0 share extra
  shift
  local -a len=() typ=()
  local c
  for c in "$@"; do
    case $c in
      L*) len+=(${c:1}); typ+=(F); fixed+=${c:1} ;;
      P*) len+=($(( N * ${c:1} / 100 ))); typ+=(F); (( fixed += N * ${c:1} / 100 )) ;;
      M*) len+=(${c:1}); typ+=(M); nm+=1 ;;
    esac
  done
  rest=N-fixed
  if (( nm )); then
    (( rest < 0 )) && rest=0
    share=rest/nm extra=rest-share*nm
    for ((i = 0; i < ${#len[@]}; i++)); do
      [[ ${typ[i]} == M ]] || continue
      (( len[i] = share + (extra > 0), extra -= (extra > 0) ))
    done
  elif (( rest > 0 )); then
    (( len[${#len[@]} - 1] += rest ))
  fi
  rest=-rest                                   # overflow to take back, last first
  for ((i = ${#len[@]} - 1; i >= 0 && rest > 0; i--)); do
    [[ ${typ[i]} == F ]] || continue
    k=len[i]; (( k > rest )) && k=rest
    (( len[i] -= k, rest -= k ))
  done
  TUI_SPLIT=()
  for ((i = 0; i < ${#len[@]}; i++)); do TUI_SPLIT+=("$off" "${len[i]}"); (( off += len[i] )); done
}
declare -ga TUI_SPLIT=()

# ---- block: bordered panel with titles ---------------------------------------
declare -ga TUI_BOX=('╭' '╮' '╰' '╯' '─' '│')          # ('+' '+' '+' '+' '-' '|') for ASCII

# tui::block X Y W H [SID] — draw the border; the inner area is X+1 Y+1 W-2 H-2.
tui::block() {
  local -i x=$1 y=$2 w=$3 h=$4 i
  local sid=${5:-$TUI_DEF} hl
  (( w >= 2 && h >= 2 )) || return 0
  printf -v hl '%*s' $((w - 2)) ''
  hl=${hl// /${TUI_BOX[4]}}
  tui::put "$x" "$y" "${TUI_BOX[0]}$hl${TUI_BOX[1]}" "$sid"
  tui::put "$x" $((y + h - 1)) "${TUI_BOX[2]}$hl${TUI_BOX[3]}" "$sid"
  for ((i = y + 1; i < y + h - 1; i++)); do
    tui::put "$x" "$i" "${TUI_BOX[5]}" "$sid"
    tui::put $((x + w - 1)) "$i" "${TUI_BOX[5]}" "$sid"
  done
}

# tui::block_title X Y W [left|right] — place the current line in a block's top
# (or, with Y = bottom row, bottom) border.
tui::block_title() {
  local -i x=$1 y=$2 w=$3
  if [[ ${4:-left} == right ]]; then
    tui::ln_put $((x + w - 1 - (TUI_LW < w - 2 ? TUI_LW : w - 2))) "$y" $((w - 2))
  else
    tui::ln_put $((x + 1)) "$y" $((w - 2))
  fi
}

# tui::fill X Y W H [SID] — blank a rectangle (Ratatui's Clear).
tui::fill() {
  local -i y w=$3
  (( w > 0 )) || return 0
  local c=$TUI_BLANK_G
  while (( ${#c} < w * 4 )); do c+=$c; done
  tui::_rep "${5:-$TUI_DEF}" "$w"
  for ((y = $2; y < $2 + $4; y++)); do tui::put_cells "$1" "$y" "${c:0:w*4}" "$REPLY" "$w"; done
}

# ---- scrollbar ---------------------------------------------------------------
declare -g TUI_THUMB='┃' TUI_TRACK='│'

# tui::vscroll X Y H OFFSET LEN THUMB-SID TRACK-SID — nothing when LEN fits in H.
tui::vscroll() {
  local -i x=$1 y=$2 h=$3 off=$4 len=$5 thumb top i
  (( len > h && h > 0 )) || return 0
  thumb=h*h/len; (( thumb < 1 )) && thumb=1; (( thumb > h )) && thumb=h
  top=$(( (off * (h - thumb) + (len - h) / 2) / (len - h) ))
  for ((i = 0; i < h; i++)); do
    if (( i >= top && i < top + thumb )); then tui::put "$x" $((y + i)) "$TUI_THUMB" "$6"
    else tui::put "$x" $((y + i)) "$TUI_TRACK" "$7"; fi
  done
}

# ---- input -------------------------------------------------------------------
# tui::key TIMEOUT -> TUI_K, empty on timeout (status 1). Names: up down left right
# home end pgup pgdn insert delete backtab enter tab backspace esc, C-a..C-z, M-x
# (alt), unknown; otherwise the character itself (UTF-8 reassembled under LC_ALL=C).
TUI_CTL=(@ a b c d e f g h i j k l m n o p q r s t u v w x y z)
tui::key() {
  TUI_K=''
  local c r s
  local -i n
  IFS= read -rsn1 -d '' -t "$1" c || return 1
  case $c in
    $'\e')
      IFS= read -rsn1 -d '' -t 0.02 r || { TUI_K=esc; return 0; }
      if [[ $r == '[' ]]; then
        s=''
        while IFS= read -rsn1 -d '' -t 0.02 r; do s+=$r; [[ $r == [@-~] ]] && break; done
      elif [[ $r == O ]]; then
        IFS= read -rsn1 -d '' -t 0.02 s
      else
        TUI_K=M-$r; return 0
      fi
      case $s in
        A) TUI_K=up ;; B) TUI_K=down ;; C) TUI_K=right ;; D) TUI_K=left ;;
        H | 1~ | 7~) TUI_K=home ;; F | 4~ | 8~) TUI_K=end ;;
        5~) TUI_K=pgup ;; 6~) TUI_K=pgdn ;; 2~) TUI_K=insert ;; 3~) TUI_K=delete ;;
        Z) TUI_K=backtab ;; *) TUI_K=unknown ;;
      esac ;;
    $'\r' | $'\n') TUI_K=enter ;;
    $'\t') TUI_K=tab ;;
    $'\x7f' | $'\b') TUI_K=backspace ;;
    [$'\x01'-$'\x1a'])
      printf -v n '%d' "'$c"; TUI_K=C-${TUI_CTL[n]} ;;
    [$'\xc0'-$'\xdf']) IFS= read -rsn1 -d '' -t 0.02 r; TUI_K=$c$r ;;
    [$'\xe0'-$'\xef']) IFS= read -rsn2 -d '' -t 0.02 r; TUI_K=$c$r ;;
    [$'\xf0'-$'\xf7']) IFS= read -rsn3 -d '' -t 0.02 r; TUI_K=$c$r ;;
    *) TUI_K=$c ;;
  esac
  return 0
}

# ---- clipboard (OSC 52) ------------------------------------------------------
TUI_B64=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/
# tui::base64 TEXT -> REPLY (bytes, so call under LC_ALL=C)
tui::base64() {
  local s=$1 o='' t=$TUI_B64
  local -i i n=${#1} a b c v
  for ((i = 0; i < n; i += 3)); do
    printf -v a '%d' "'${s:i:1}"
    b=0 c=0
    (( i + 1 < n )) && printf -v b '%d' "'${s:i+1:1}"
    (( i + 2 < n )) && printf -v c '%d' "'${s:i+2:1}"
    (( v = a << 16 | b << 8 | c ))
    o+=${t:v>>18&63:1}${t:v>>12&63:1}
    if (( i + 1 < n )); then o+=${t:v>>6&63:1}; else o+='='; fi
    if (( i + 2 < n )); then o+=${t:v&63:1}; else o+='='; fi
  done
  REPLY=$o
}
tui::osc52() { tui::base64 "$1"; printf '\e]52;c;%s\a' "$REPLY" >&"$TUI_FD"; }

# tui::ln_cell TEXT W [SID] [PAD-SID] — append TEXT fitted to exactly W columns
# (ln_add + ln_fit in one call). Printable ASCII takes a fast path with no width
# lookup; anything else falls back to ln_add/ln_fit.
tui::ln_cell() {
  local t=$1 sid=${3:-$TUI_DEF} pad=${4:-$TUI_DEF}
  local -i w=$2 n=${#1}
  if [[ $t != *[!\ -~]* ]] && (( w <= TUI_W && (n <= w || w >= TUI_ELLW) )); then
    if (( n > w )); then
      n=w-TUI_ELLW; t=${t:0:n}
      TUI_LC+=${t//?/&$'\1\1\1'}$TUI_ELLC
      TUI_LS+=${TUI_REP[$sid]:0:n*2}${TUI_REP[$pad]:0:TUI_ELLW*2}
    else
      TUI_LC+=${t//?/&$'\1\1\1'}${TUI_BLANK_G:0:(w-n)*4}
      TUI_LS+=${TUI_REP[$sid]:0:n*2}${TUI_REP[$pad]:0:(w-n)*2}
    fi
    TUI_LW+=w
  else
    local -i f=TUI_LW
    tui::ln_add "$t" "$sid"; tui::ln_fit "$w" "$pad" "$f"
  fi
}

# tui::ln_cell_left TEXT W [SID] [PAD-SID] — like ln_cell, but a long TEXT loses its
# start: the ellipsis goes in front (text.rs truncate_left), then pad to W.
tui::ln_cell_left() {
  local t=$1 sid=${3:-$TUI_DEF} pad=${4:-$TUI_DEF}
  local -i w=$2 n=${#1} k
  if [[ $t != *[!\ -~]* ]] && (( w <= TUI_W && w >= TUI_ELLW )); then
    if (( n > w )); then
      k=w-TUI_ELLW; t=${t:n-k}
      TUI_LC+=$TUI_ELLC${t//?/&$'\1\1\1'}
      TUI_LS+=${TUI_REP[$sid]:0:w*2}
    else
      TUI_LC+=${t//?/&$'\1\1\1'}${TUI_BLANK_G:0:(w-n)*4}
      TUI_LS+=${TUI_REP[$sid]:0:n*2}${TUI_REP[$pad]:0:(w-n)*2}
    fi
    TUI_LW+=w
  else
    local -i f=TUI_LW
    tui::ln_add_left "$t" "$w" "$sid"; tui::ln_fit "$w" "$pad" "$f"
  fi
}
