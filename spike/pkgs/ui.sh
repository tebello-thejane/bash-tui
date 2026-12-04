#!/usr/bin/env bash
# pkgs/ui.sh — draws one frame of the pkgs TUI (port of tui-rust/src/ui.rs) from the
# app state (A_*, app.sh) and the model (PK_*, SRC_*, model.sh). Source after core.sh.

# ---- theme and glyphs (theme.rs) ---------------------------------------------

ui::hex() { printf -v REPLY '%d;%d;%d' "0x${1:0:2}" "0x${1:2:2}" "0x${1:4:2}"; }

# ui::theme rgb|ansi|mono
ui::theme() {
  local d=$1 muted border accent accent2 ok warn err sel_bg on_accent chip_bg
  declare -gA S_SRC=()
  case $d in
    rgb)
      ui::hex 7f88ad; muted=$REPLY;   ui::hex 4a5275; border=$REPLY
      ui::hex 7aa2f7; accent=$REPLY;  ui::hex bb9af7; accent2=$REPLY
      ui::hex 9ece6a; ok=$REPLY;      ui::hex e0af68; warn=$REPLY
      ui::hex f7768e; err=$REPLY;     ui::hex 2c3a66; sel_bg=$REPLY
      ui::hex 16161e; on_accent=$REPLY; ui::hex 2a2f45; chip_bg=$REPLY ;;
    ansi)
      muted=90 border=90 accent=34 accent2=35 ok=32 warn=33 err=31 ;;
  esac
  tui::sty '' '' 0; S_TEXT=$REPLY
  tui::sty '' '' 1; S_BOLD=$REPLY
  if [[ $d == mono ]]; then
    tui::sty '' '' 2;  S_MUTED=$REPLY
    tui::sty '' '' 6;  S_STALE=$REPLY
    S_BORDER=$S_MUTED
    S_BFOCUS=$S_BOLD S_ACCENT=$S_TEXT S_ACCB=$S_BOLD S_OK=$S_TEXT S_WARN=$S_TEXT
    S_ERR=$S_BOLD S_HEADER=$S_BOLD S_KEY=$S_BOLD
    tui::sty '' '' 17; S_CHIP=$REPLY
    tui::sty '' '' 16; S_SEL=$REPLY
    tui::sty '' '' 8;  S_SELU=$REPLY
    tui::sty '' '' 9;  S_MATCH=$REPLY
    S_REC=("$S_TEXT" "$S_TEXT" "$S_TEXT" "$S_MUTED")
    return
  fi
  tui::sty "$muted" '' 0;  S_MUTED=$REPLY
  tui::sty "$muted" '' 4;  S_STALE=$REPLY
  tui::sty "$border" '' 0; S_BORDER=$REPLY
  tui::sty "$accent" '' 1; S_BFOCUS=$REPLY S_ACCB=$REPLY
  tui::sty "$accent" '' 0; S_ACCENT=$REPLY
  tui::sty "$accent2" '' 1; S_HEADER=$REPLY
  tui::sty "$ok" '' 0;     S_OK=$REPLY
  tui::sty "$ok" '' 1;     S_OKB=$REPLY
  tui::sty "$warn" '' 0;   S_WARN=$REPLY
  tui::sty "$err" '' 1;    S_ERR=$REPLY
  tui::sty "$warn" '' 1;   S_MATCH=$REPLY
  S_REC=("$S_OKB" "$S_OK" "$S_TEXT" "$S_MUTED")
  if [[ $d == rgb ]]; then
    tui::sty "$on_accent" "$accent" 1; S_CHIP=$REPLY
    tui::sty "$accent" "$chip_bg" 1;   S_KEY=$REPLY
    tui::sty '' "$sel_bg" 1;           S_SEL=$REPLY
    tui::sty '' "$chip_bg" 0;          S_SELU=$REPLY
  else
    tui::sty 30 44 1;     S_CHIP=$REPLY
    tui::sty "$accent" '' 1; S_KEY=$REPLY
    tui::sty '' '' 16;    S_SEL=$REPLY
    tui::sty '' '' 8;     S_SELU=$REPLY
  fi
  # one hue per known source (theme.rs SOURCE_HUES)
  local -a ids=(apt snap flatpak brew cargo uv npm pnpm go pipx webi loose)
  local -a hex=(f7768e ff9e64 7aa2f7 e0af68 bb9af7 9ece6a 7dcfff 2ac3de 73daca c3e88d f5a9d0 a9b1d6)
  local -a ansi=(31 91 34 33 35 32 36 96 92 93 95 37)
  local -i i
  for ((i = 0; i < 12; i++)); do
    if [[ $d == rgb ]]; then ui::hex "${hex[i]}"; tui::sty "$REPLY" '' 0
    else tui::sty "${ansi[i]}" '' 0; fi
    S_SRC[${ids[i]}]=$REPLY
  done
  UI_HUES_RGB=("${hex[@]}") UI_HUES_ANSI=("${ansi[@]}") UI_DEPTH=$d
}

# ui::src_style ID -> REPLY (unknown ids hash onto the wheel, theme.rs:276-280)
ui::src_style() {
  REPLY=${S_SRC[$1]-}
  [[ -n $REPLY ]] && return
  if [[ $UI_DEPTH == mono ]]; then REPLY=$S_TEXT; return; fi
  local -i h=7 i b
  for ((i = 0; i < ${#1}; i++)); do printf -v b '%d' "'${1:i:1}"; (( h = (h * 31 + b) & 0x7fffffffffffffff )); done
  (( h %= 12 ))
  if [[ $UI_DEPTH == rgb ]]; then ui::hex "${UI_HUES_RGB[h]}"; tui::sty "$REPLY" '' 0
  else tui::sty "${UI_HUES_ANSI[h]}" '' 0; fi
  S_SRC[$1]=$REPLY
}

# ui::glyphs 0|1 (ascii)
ui::glyphs() {
  if (( $1 )); then
    G_ELL=... G_CHECK='[x]' G_UNCHECK='[ ]' G_ERROR='!' G_DONE=' ' G_NONE=- G_CURSOR='>'
    G_ASC='^' G_DESC=v G_DOT='|' G_LIVE='*' G_UPDOWN=up/down
    G_SPIN=('|' / - '\')
    TUI_BOX=(+ + + + - '|') TUI_THUMB='#' TUI_TRACK='|'
    TUI_ELLC=$'.\1\1\1.\1\1\1.\1\1\1' TUI_ELLW=3
    G_UP=Up G_DOWN=Down G_LEFT=Left
  else
    G_ELL=… G_CHECK=● G_UNCHECK=○ G_ERROR=✗ G_DONE=' ' G_NONE=– G_CURSOR=▌
    G_ASC=▲ G_DESC=▼ G_DOT=· G_LIVE=● G_UPDOWN=↑↓
    G_SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    TUI_BOX=('╭' '╮' '╰' '╯' '─' '│') TUI_THUMB='┃' TUI_TRACK='│'
    TUI_ELLC=$'\xe2\x80\xa6\x01' TUI_ELLW=1
    G_UP=↑ G_DOWN=↓ G_LEFT=←
  fi
  UI_ASCII=$1
}

# ---- small helpers -----------------------------------------------------------

# ui::w TEXT -> REPLY display width
ui::w() {
  if [[ $1 == *[$'\x80'-$'\xff']* ]]; then tui::cells "$1"; REPLY=$REPLY_W; else REPLY=${#1}; fi
}

# ui::tilde PATH -> REPLY (whole leading component only, text.rs tilde)
ui::tilde() {
  local h=$A_HOME
  if [[ -n $h && $1 == "$h" ]]; then REPLY='~'
  elif [[ -n $h && $1 == "$h"/* ]]; then REPLY="~${1:${#h}}"
  else REPLY=$1; fi
}

# ui::marked TEXT POSITIONS BASE — append TEXT to the line, the characters at the
# space-separated character indices POSITIONS styled BASE patched with S_MATCH.
ui::marked() {
  tui::cells "$1"
  local c=$REPLY s mark p
  local -i n=REPLY_W
  tui::_rep "$3" "$n"; s=$REPLY
  tui::patch "$3" "$S_MATCH"; mark=$REPLY
  if (( n == ${#1} )) || [[ $1 != *[$'\x80'-$'\xff']* ]]; then   # one cell per char
    for p in $2; do (( p < n )) && s=${s:0:p*2}$mark${s:p*2+2}; done
  fi
  TUI_LC+=$c TUI_LS+=$s TUI_LW+=n
}

# Lines collected for a panel: UI_LC[] UI_LS[] UI_LW[]
ui::lines_reset() { UI_LC=() UI_LS=() UI_LW=(); }
ui::push() { UI_LC+=("$TUI_LC") UI_LS+=("$TUI_LS") UI_LW+=("$TUI_LW"); }

# ui::panel X Y W H TITLE FOCUSED — bordered block, title bold (accent when focused)
ui::panel() {
  if (( $6 )); then tui::block "$1" "$2" "$3" "$4" "$S_BFOCUS"
  else tui::block "$1" "$2" "$3" "$4" "$S_BORDER"; fi
  tui::ln; if (( $6 )); then tui::ln_add " $5 " "$S_ACCB"; else tui::ln_add " $5 " "$S_BOLD"; fi
}

# ---- frame -------------------------------------------------------------------

ui::render() {
  local -i W=TUI_W H=TUI_H compact
  tui::clear
  TUI_CURSOR=''
  if (( W < 20 || H < 5 )); then tui::put 0 0 "pkgs-tui: terminal too small"; return; fi
  compact=$(( W < 80 || H < 24 ))
  A_COMPACT=$compact
  (( compact )) && [[ $A_FOCUS == sidebar ]] && A_FOCUS=table
  ui::header "$W"
  ui::filter "$W"
  local -i by=2 bh=H-3 mx=0 mw=W tx ty tw th dx dy dw dh det=0
  if (( A_SIDEBAR && ! compact )); then
    tui::split "$W" L24 M20
    ui::sidebar 0 "$by" "${TUI_SPLIT[1]}" "$bh"
    mx=${TUI_SPLIT[2]} mw=${TUI_SPLIT[3]}
  fi
  tx=mx ty=by tw=mw th=bh
  if (( A_DETAILS && ! compact )); then
    det=1
    if (( W >= 150 )); then
      dw=mw*2/5; (( dw < 48 )) && dw=48; (( dw > 72 )) && dw=72
      tui::split "$mw" M40 "L$dw"
      tw=${TUI_SPLIT[1]} dx=mx+${TUI_SPLIT[2]} dw=${TUI_SPLIT[3]} dy=by dh=bh
    else
      dh=bh-9; (( dh > 12 )) && dh=12; (( dh < 0 )) && dh=0
      tui::split "$bh" M5 "L$dh"
      th=${TUI_SPLIT[1]} dy=by+${TUI_SPLIT[2]} dh=${TUI_SPLIT[3]} dx=mx dw=mw
    fi
  fi
  ui::table "$tx" "$ty" "$tw" "$th"
  (( det )) && ui::details "$dx" "$dy" "$dw" "$dh" $(( W >= 150 ))
  ui::footer "$W" $((H - 1)) "$compact"
  [[ $A_OVERLAY == help ]] && ui::help "$W" "$H"
  return 0
}

# ---- header ------------------------------------------------------------------

ui::header() {
  local -i W=$1 x=7 w rw limit
  local rc rs label n ls cs
  tui::ln; tui::ln_add pkgs "$S_HEADER"; tui::ln_put 1 0 $((W - 1))
  # freshness, right-aligned
  tui::ln
  case $A_LIVE in
    done)
      tui::ln_add "$G_LIVE live" "$S_OK"
      [[ ${#RUN_GENERATED} -ge 16 ]] && tui::ln_add " ${RUN_GENERATED:11:5}" "$S_MUTED" ;;
    failed) tui::ln_add "$G_ERROR pkgs failed" "$S_ERR" ;;
  esac
  rc=$TUI_LC rs=$TUI_LS rw=TUI_LW
  limit=W-rw-2; (( limit < 0 )) && limit=0
  local -a labels=(All "Recent $A_WINDOW" Diff Dups) counts=(" $A_CNT_ALL" " $A_CNT_RECENT" '' '') views=(all recent diff dups)
  local -i k
  for ((k = 0; k < 4; k++)); do
    label=${labels[k]} n=${counts[k]}
    w=${#label}+${#n}+2
    (( x + w > limit )) && break
    if [[ ${views[k]} == "$A_VIEW" ]]; then ls=$S_CHIP cs=$S_CHIP; else ls=$S_TEXT cs=$S_MUTED; fi
    tui::ln; tui::ln_add " $label" "$ls"; tui::ln_add "$n " "$cs"; tui::ln_put "$x" 0 "$w"
    x+=w+1
  done
  if (( rw + 2 <= W && rw > 0 )); then
    TUI_LC=$rc TUI_LS=$rs TUI_LW=rw; tui::ln_put $((W - rw - 1)) 0 "$rw"
  fi
}

ui::filter() {
  local -i W=$1 focused=0 rw m
  [[ $A_FOCUS == filter ]] && focused=1
  local right
  tui::ln
  if (( focused )); then tui::ln_add " / " "$S_ACCB"; else tui::ln_add " / " "$S_MUTED"; fi
  if [[ -z $A_FILTER ]] && (( ! focused )); then tui::ln_add "filter by name or command" "$S_MUTED"
  else tui::ln_add "$A_FILTER" "$S_BOLD"; fi
  if [[ -z $A_FILTER ]]; then right="$PK_VIS_N packages"; else right="$PK_VIS_N of $A_VIEW_TOTAL packages"; fi
  rw=${#right}
  m=W-rw-2; (( m < 0 )) && m=0
  tui::ln_put 0 1 "$m"
  (( rw + 2 < W )) && tui::put $((W - rw - 1)) 1 "$right" "$S_MUTED"
  if (( focused )); then
    ui::w "$A_FILTER"; m=3+REPLY; (( m > W - 1 )) && m=W-1
    TUI_CURSOR="$m 1"
  fi
}

# ---- sidebar -----------------------------------------------------------------

ui::sidebar() {
  local -i x=$1 y=$2 w=$3 h=$4 focused=0 iw ih rows i fixed room cw idw from
  [[ $A_FOCUS == sidebar ]] && focused=1
  ui::panel "$x" "$y" "$w" "$h" Sources "$focused"; tui::block_title "$x" "$y" "$w"
  iw=w-2 ih=h-2
  rows=SRC_N; (( rows > ih )) && rows=ih
  local id hint check cks count cs state ss ns
  for ((i = 0; i < rows; i++)); do
    id=${SRC_ID[i]}
    local skey="s$i|$iw|$focused$(( i == A_SSEL ))|${SRC_ON[$id]:-1}|${A_SRCROWS[$id]:-0}"
    if ! ui::memo_get "$skey"; then
    if (( i < 9 )); then hint=$((i + 1)); elif (( i == 9 )); then hint=0; else hint=' '; fi
    if (( ${SRC_ON[$id]:-1} )); then check=$G_CHECK; ui::src_style "$id"; cks=$REPLY ns=$S_TEXT
    else check=$G_UNCHECK cks=$S_MUTED ns=$S_MUTED; fi
    count=${A_SRCROWS[$id]:-0}
    if (( ! ${SRC_AVAIL[i]:-1} )); then count=$G_NONE cs=$S_MUTED state=' ' ss=$S_MUTED
    elif (( ! ${SRC_ENABLED[i]:-1} )); then count=off cs=$S_MUTED state=' ' ss=$S_MUTED
    elif [[ -n ${SRC_ERR[i]-} ]]; then cs=$S_STALE state=$G_ERROR ss=$S_ERR
    else cs=$S_TEXT state=$G_DONE ss=$S_OK; fi
    ui::w "$check"; fixed=6+${#hint}+REPLY
    ui::w "$state"; fixed+=REPLY
    room=iw-fixed; (( room < 0 )) && room=0
    ui::w "$count"; cw=REPLY; (( cw > room )) && cw=room
    idw=room-cw-1; (( idw < 0 )) && idw=0
    tui::ln; tui::ln_add " "; tui::ln_add "$hint" "$S_MUTED"; tui::ln_add " "
    tui::ln_add "$check" "$cks"; tui::ln_add " "
    from=TUI_LW; tui::ln_add "$id" "$ns"; tui::ln_fit "$idw" "$S_TEXT" "$from"
    tui::ln_add " "; tui::ln_add "$count" "$cs"; tui::ln_add " "; tui::ln_add "$state" "$ss"
    if (( i == A_SSEL && focused )); then tui::ln_fit "$iw"; tui::ln_patch "$S_SEL"; fi
    ui::memo_put "$skey"; fi
    tui::ln_put $((x + 1)) $((y + 1 + i)) "$iw"
  done
}

# ---- table -------------------------------------------------------------------

# ui::colmax — widest name/version/source over the visible rows, once per filter
# result (app::rebuild), not per frame. Width tables are associative: bash indexed
# arrays are linked lists, so random access in display order walks the list.
ui::colmax() {
  local -i name=4 version=7 source=6 i v
  for i in "${PK_VIS[@]}"; do
    v=${A_WNAME[$i]}
    [[ -n ${PK_HITBIN[i]-} ]] && v+=${#PK_HITBIN[i]}+2
    (( v > name )) && name=v
    (( A_WVER[$i] > version )) && version=${A_WVER[$i]}
    (( A_WSRC[$i] > source )) && source=${A_WSRC[$i]}
    (( name >= 34 && version >= 16 && source >= 10 )) && break
  done
  (( A_MAXN = name, A_MAXV = version, A_MAXS = source ))
}

# ui::columns ROWS_W -> C_NAME C_VER C_SRC C_WHEN C_PATH (ui.rs columns())
ui::columns() {
  local -i w=$1 name=A_MAXN version=A_MAXV source=A_MAXS fixed avail
  (( name < 6 )) && name=6; (( name > 34 )) && name=34
  (( source < 8 )) && source=8; (( source > 10 )) && source=10
  (( version < 9 )) && version=9; (( version > 16 )) && version=16
  if [[ $A_VIEW == recent ]] && (( w >= 88 )); then (( C_WHEN = 24 )); else (( C_WHEN = 11 )); fi
  fixed=2+version+source+C_WHEN+8
  avail=w-fixed; (( avail < 0 )) && avail=0
  (( C_VER = version, C_SRC = source ))
  if (( avail >= name + 12 )); then (( C_NAME = name, C_PATH = avail - name ))
  else (( C_NAME = avail + 2 > 4 ? avail + 2 : 4, C_PATH = 0 )); fi
}

ui::sort_arrow() { # KEY REV -> REPLY
  local -i down=0
  [[ $1 == installed ]] && down=1
  (( $2 )) && down=!down
  if (( down )); then REPLY=$G_DESC; else REPLY=$G_ASC; fi
}

ui::table() {
  local -i x=$1 y=$2 w=$3 h=$4 focused=1 ix iy iw ih bh len scroll rw line i sel from
  [[ $A_FOCUS == sidebar ]] && focused=0
  local key=${A_SORT[$A_VIEW]} title
  local -i rev=${A_REV[$A_VIEW]}
  if [[ $A_VIEW == recent ]]; then title="Recent $G_DOT $A_WINDOW"; else title=Packages; fi
  ui::panel "$x" "$y" "$w" "$h" "$title" "$focused"; tui::block_title "$x" "$y" "$w"
  ui::sort_arrow "$key" "$rev"; local arrow=$REPLY
  tui::ln; tui::ln_add " sort " "$S_MUTED"; tui::ln_add "$key $arrow " "$S_ACCENT"
  tui::block_title "$x" "$y" "$w" right
  ix=x+1 iy=y+1 iw=w-2 ih=h-2
  (( ih < 2 || iw < 10 )) && return 0
  bh=ih-1
  A_PAGE=bh; (( A_PAGE < 1 )) && A_PAGE=1
  len=PK_VIS_N
  if (( A_SEL < A_OFF )); then A_OFF=A_SEL; elif (( A_SEL >= A_OFF + bh )); then A_OFF=A_SEL+1-bh; fi
  (( A_OFF > len - bh )) && A_OFF=len-bh
  (( A_OFF < 0 )) && A_OFF=0
  if (( len == 0 )); then ui::empty "$ix" $((iy + 1)) "$iw" "$bh"; return 0; fi
  scroll=$(( len > bh ))
  rw=iw; (( scroll )) && rw=iw-2
  ui::columns "$rw"

  # header row
  local hs=$S_HEADER
  tui::ln; tui::ln_add "  "
  ui::head_cell NAME name "$C_NAME"
  ui::head_cell VERSION version "$C_VER"
  ui::head_cell SOURCE source "$C_SRC"
  ui::head_cell INSTALLED installed "$C_WHEN"
  (( C_PATH > 0 )) && ui::head_cell PATH '' "$C_PATH"
  tui::ln_put "$ix" "$iy" "$rw"

  local sels=$S_SEL mkey
  [[ $A_FOCUS == sidebar ]] && sels=$S_SELU
  local cols="$C_NAME.$C_VER.$C_SRC.$C_WHEN.$C_PATH.$rw|$A_FILTER|$(( PK_NOW / 60 ))"
  for ((line = A_OFF; line < len && line < A_OFF + bh; line++)); do
    i=${PK_VIS[line]}
    mkey="r$i|$(( line == A_SEL ))$sels|$cols"
    if ! ui::memo_get "$mkey"; then
      ui::row "$i" $(( line == A_SEL )) "$rw" "$sels"
      ui::memo_put "$mkey"
    fi
    tui::ln_put "$ix" $((iy + 1 + line - A_OFF)) "$rw"
  done
  (( scroll )) && tui::vscroll $((ix + iw - 1)) $((iy + 1)) "$bh" "$A_OFF" "$len" "$S_ACCENT" "$S_BORDER"
  return 0
}

# Memo of built lines (cells, styles, width) by a key naming everything they show.
# Drawing stays immediate-mode; only the line building is skipped on a hit.
declare -gA UI_MC=() UI_MS=() UI_MW=() UI_DN=() UI_TC=() UI_TS=() UI_TW=()
declare -ga UI_DC=() UI_DS=() UI_DW=()
ui::memo_get() {
  [[ -n ${UI_MW[$1]-} ]] || return 1
  TUI_LC=${UI_MC[$1]} TUI_LS=${UI_MS[$1]} TUI_LW=${UI_MW[$1]}
}
ui::memo_put() {
  (( ${#UI_MW[@]} > 5000 )) && UI_MC=() UI_MS=() UI_MW=()
  UI_MC[$1]=$TUI_LC UI_MS[$1]=$TUI_LS UI_MW[$1]=$TUI_LW
}

# ui::row I SELECTED ROWS_W SEL-STYLE — one package row into the current line
ui::row() {
  local -i i=$1 sel=$2 rw=$3 from quiet=0
  local base=$S_TEXT ns src_s when_s v
  (( PK_REQ[i] )) || { base=$S_MUTED quiet=1; }
  tui::ln
  if (( sel )); then tui::ln_add "$G_CURSOR " "$S_ACCENT"; else tui::ln_cell '' 2; fi
  # NAME, matched characters marked, then the bin the filter hit
  ns=$base
  (( quiet )) || { tui::patch "$base" "$S_BOLD"; ns=$REPLY; }
  if [[ -z $A_FILTER ]]; then
    tui::ln_cell "${PK_NAME[i]}" "$C_NAME" "$ns" "$base"
  else
    from=TUI_LW
    if [[ -z ${PK_HITBIN[i]-} ]]; then
      pk::positions "${PK_NAME[i]}" "$A_FILTER"; ui::marked "${PK_NAME[i]}" "$REPLY" "$ns"
    else
      tui::ln_add "${PK_NAME[i]}" "$ns"; tui::ln_add "  " "$base"
      pk::positions "${PK_HITBIN[i]}" "$A_FILTER"; ui::marked "${PK_HITBIN[i]}" "$REPLY" "$S_MUTED"
    fi
    tui::ln_fit "$C_NAME" "$base" "$from"
  fi
  # the rest depends only on the package, the column widths and the minute: cached
  local tkey="t$i|$C_NAME.$C_VER.$C_SRC.$C_WHEN.$C_PATH|$(( PK_NOW / 60 ))"
  if [[ -n ${UI_TW[$tkey]-} ]]; then
    TUI_LC+=${UI_TC[$tkey]} TUI_LS+=${UI_TS[$tkey]} TUI_LW+=${UI_TW[$tkey]}
  else
  local hc=$TUI_LC hs=$TUI_LS; local -i hw=TUI_LW
  tui::ln
  tui::ln_cell '' 2
  # VERSION
  if (( PK_HASVER[i] )); then tui::ln_cell "${PK_VER[i]}" "$C_VER" "$base" "$base"
  else tui::ln_cell "$G_NONE" "$C_VER" "$base" "$base"; fi
  tui::ln_cell '' 2
  # SOURCE
  if (( quiet )); then src_s=$base; else ui::src_style "${PK_SRC[i]}"; src_s=$REPLY; fi
  tui::ln_cell "${PK_SRC[i]}" "$C_SRC" "$src_s" "$base"
  tui::ln_cell '' 2
  # INSTALLED
  if [[ -n ${PK_EPOCH[i]} ]]; then
    if (( quiet )); then when_s=$base; else pk::recency "${PK_EPOCH[i]}"; when_s=${S_REC[REPLY]}; fi
    pk::relative "${PK_EPOCH[i]}"; v=$REPLY
    if (( C_WHEN >= 22 )); then
      from=TUI_LW
      tui::ln_add "$v" "$when_s"
      tui::ln_pad $(( (8 - ${#v} > 0 ? 8 - ${#v} : 0) + 1 )) "$base"
      pk::absolute_short "${PK_TS[i]}"; tui::ln_add "$REPLY" "$S_MUTED"
      tui::ln_fit "$C_WHEN" "$base" "$from"
    else
      tui::ln_cell "$v" "$C_WHEN" "$when_s" "$base"
    fi
  else
    tui::ln_cell "$G_NONE" "$C_WHEN" "$S_MUTED" "$base"
  fi
  # PATH, cut on the left
  if (( C_PATH > 0 )); then
    tui::ln_cell '' 2
    if [[ -n ${PK_PATH[i]} ]]; then
      ui::tilde "${PK_PATH[i]}"
      if (( quiet )); then tui::ln_cell_left "$REPLY" "$C_PATH" "$base" "$base"
      else tui::ln_cell_left "$REPLY" "$C_PATH" "$S_MUTED" "$base"; fi
    else
      tui::ln_cell "$G_NONE" "$C_PATH" "$base" "$base"
    fi
  fi
  (( ${#UI_TW[@]} > 5000 )) && UI_TC=() UI_TS=() UI_TW=()
  UI_TC[$tkey]=$TUI_LC UI_TS[$tkey]=$TUI_LS UI_TW[$tkey]=$TUI_LW
  TUI_LC=$hc$TUI_LC TUI_LS=$hs$TUI_LS TUI_LW+=hw
  fi
  if (( sel )); then tui::ln_fit "$rw"; tui::ln_patch "$4"; fi
}

# ui::head_cell LABEL SORTKEY WIDTH — appends to the current line, then a gap
ui::head_cell() {
  local label=$1
  local -i from=TUI_LW
  if [[ -n $2 && $2 == "${A_SORT[$A_VIEW]}" ]]; then
    ui::sort_arrow "$2" "${A_REV[$A_VIEW]}"; label+=" $REPLY"
  fi
  tui::ln_add "$label" "$S_HEADER"; tui::ln_fit "$3" "$S_TEXT" "$from"; tui::ln_add "  "
}

# ui::empty X Y W H — the centred message of an empty table
ui::empty() {
  local -i x=$1 y=$2 w=$3 h=$4 k n
  ui::lines_reset
  local any=0 id
  for id in "${SRC_ID[@]}"; do (( ${SRC_ON[$id]:-1} )) && any=1; done
  if (( SRC_N > 0 && ! any )); then
    tui::ln; tui::ln_add "Every source is unchecked."; ui::push
    tui::ln; tui::ln_add "Press a to show them all." "$S_MUTED"; ui::push
  elif (( PK_N == 0 )); then
    tui::ln; tui::ln_add "No packages."; ui::push
  elif (( A_VIEW_TOTAL == 0 )) && [[ $A_VIEW == recent ]]; then
    tui::ln; tui::ln_add "Nothing installed in the last $A_WINDOW."; ui::push
    tui::ln; tui::ln_add "Press N to widen the window." "$S_MUTED"; ui::push
  else
    local q=$A_FILTER
    ui::w "$q"
    if (( REPLY > 30 )); then tui::ln; TUI_ELLC_SAVE=$TUI_ELLC; tui::ln_add "$q"; local -i ew=TUI_ELLW
      TUI_ELLC=$'.\1\1\1.\1\1\1.\1\1\1' TUI_ELLW=3; tui::ln_fit 30; TUI_ELLC=$TUI_ELLC_SAVE TUI_ELLW=ew
      q=${TUI_LC//$'\1'/}; fi
    tui::ln; tui::ln_add "No package matches \"$q\"."; ui::push
  fi
  n=${#UI_LC[@]}
  for ((k = 0; k < n && k < h; k++)); do
    TUI_LC=${UI_LC[k]} TUI_LS=${UI_LS[k]} TUI_LW=${UI_LW[k]}
    tui::ln_put $((x + (w - TUI_LW > 0 ? (w - TUI_LW) / 2 : 0))) $((y + (h - n > 0 ? (h - n) / 2 : 0) + k)) "$w"
  done
}

# ---- details -----------------------------------------------------------------

ui::field() { # LABEL — starts a line with the muted, padded label
  local l; printf -v l ' %-12s' "$1"
  tui::ln; tui::ln_add "$l" "$S_MUTED"
}
ui::sep() { tui::ln_add " $G_DOT " "$S_MUTED"; }
ui::keycap() { tui::ln_add " $1 " "$S_KEY"; }

ui::command_line() { # KEY LABEL COMMAND
  local l; printf -v l ' %-8s' "$2"
  tui::ln; tui::ln_add " "; ui::keycap "$1"; tui::ln_add "$l" "$S_MUTED"
  if [[ -n $3 ]]; then tui::ln_add "$3"; else tui::ln_add "$G_NONE" "$S_MUTED"; fi
  ui::push
}

# ui::package_lines I TALL
ui::package_lines() {
  local -i i=$1 tall=$2
  local id=${PK_ID[i]-} b o k val e kv
  tui::ln; tui::ln_add " "; tui::ln_add "${PK_NAME[i]}" "$S_BOLD"; tui::ln_add " "
  if (( PK_HASVER[i] )); then tui::ln_add "${PK_VER[i]}" "$S_ACCENT"; else tui::ln_add "$G_NONE" "$S_ACCENT"; fi
  ui::sep; ui::src_style "${PK_SRC[i]}"; tui::ln_add "${PK_SRC[i]}" "$REPLY"
  [[ -n ${PK_SCOPE[i]} ]] && { ui::sep; tui::ln_add "${PK_SCOPE[i]}"; }
  ui::sep
  if (( PK_REQ[i] )); then tui::ln_add requested; else tui::ln_add dependency "$S_MUTED"; fi
  [[ $id == "${PK_NAME[i]}" || $id == "${PK_PATH[i]}" || $id == *$'\x1f'* ]] && id=''
  [[ -n $id ]] && (( ! tall )) && tui::ln_add "   id $id" "$S_MUTED"
  ui::push

  # installed + basis
  b=${PK_BASIS[i]}
  [[ $b == unknown ]] && b=''
  if [[ -n $b && $b == *:* ]]; then ui::tilde "${b#*:}"; b="${b%%:*}:$REPLY"; fi
  local -a inst=()
  if [[ -n ${PK_TS[i]} ]]; then
    ui::field installed
    pk::absolute "${PK_TS[i]}"; tui::ln_add "${REPLY:-${PK_TS[i]}}"
    if [[ -n ${PK_EPOCH[i]} ]]; then
      ui::sep; pk::recency "${PK_EPOCH[i]}"; local rs=${S_REC[REPLY]}
      pk::relative "${PK_EPOCH[i]}"; tui::ln_add "$REPLY" "$rs"
    fi
  else
    ui::field installed; tui::ln_add unknown "$S_MUTED"
  fi
  if [[ -n $b ]]; then
    if (( tall )); then ui::push; ui::field basis; tui::ln_add "$b" "$S_MUTED"
    else tui::ln_add "  ($b)" "$S_MUTED"; fi
  fi
  ui::push

  ui::field path
  if [[ -n ${PK_PATH[i]} ]]; then ui::tilde "${PK_PATH[i]}"; tui::ln_add "$REPLY"; else tui::ln_add "$G_NONE" "$S_MUTED"; fi
  ui::push
  if [[ -n $id ]] && (( tall )); then ui::field id; tui::ln_add "$id"; ui::push; fi

  b=${PK_BINS[i]//$'\x1f'/, } o=${PK_ORIGIN[i]}
  if [[ -n $b && -n $o ]] && (( ! tall )); then
    ui::field bins; tui::ln_add "$b"; tui::ln_add "   origin " "$S_MUTED"; tui::ln_add "$o"; ui::push
  else
    [[ -n $b ]] && { ui::field bins; tui::ln_add "$b"; ui::push; }
    [[ -n $o ]] && { ui::field origin; tui::ln_add "$o"; ui::push; }
  fi
  (( tall )) && { tui::ln; ui::push; }
  ui::command_line x remove "${PK_RM[i]}"
  ui::command_line u upgrade "${PK_UP[i]}"
  ui::command_line i info "${PK_INFO[i]}"
  (( tall )) && { tui::ln; ui::push; }

  # extra key/values
  e=${PK_EXTRA[i]}
  [[ -z $e ]] && return 0
  local -a kvs
  local IFS=$'\x1e'
  kvs=($e)
  IFS=$' \t\n'
  if (( tall )); then
    for kv in "${kvs[@]}"; do
      k=${kv%%$'\x1f'*} val=${kv#*$'\x1f'}
      ui::field "$k"; ui::tilde_all "$val"; tui::ln_add "$REPLY"; ui::push
    done
  else
    ui::field extra
    local -i first=1
    for kv in "${kvs[@]}"; do
      k=${kv%%$'\x1f'*} val=${kv#*$'\x1f'}
      (( first )) || ui::sep; first=0
      tui::ln_add "$k: " "$S_MUTED"; ui::tilde_all "$val"; tui::ln_add "$REPLY"
    done
    ui::push
  fi
}

# tilde() applied to a flattened value: it only ever rewrites a leading home
ui::tilde_all() { ui::tilde "$1"; }

ui::source_lines() {
  local -i s=A_SSEL
  (( s < SRC_N )) || return 0
  local id=${SRC_ID[s]} label=${SRC_LABEL[s]:-${SRC_ID[s]}}
  tui::ln; tui::ln_add " "; tui::ln_add "$label" "$S_BOLD"; ui::sep
  ui::src_style "$id"; tui::ln_add "$id" "$REPLY"; ui::push
  ui::field state
  if (( ! ${SRC_AVAIL[s]:-1} )); then tui::ln_add "not installed on this box" "$S_MUTED"
  elif (( ! ${SRC_ENABLED[s]:-1} )); then tui::ln_add "disabled in the pkgs config" "$S_MUTED"
  elif [[ -n ${SRC_ERR[s]-} ]]; then tui::ln_add failed "$S_ERR"
  else tui::ln_add collected "$S_OK"; fi
  ui::push
  ui::field packages; tui::ln_add "${A_SRCROWS[$id]:-0}"; ui::push
  [[ -n ${SRC_DUR[s]-} ]] && { ui::field took; tui::ln_add "${SRC_DUR[s]} ms"; ui::push; }
  ui::field shown
  if (( ${SRC_ON[$id]:-1} )); then tui::ln_add yes; else tui::ln_add no; fi
  ui::push
  [[ -n ${SRC_ERR[s]-} ]] && { ui::field error; tui::ln_add "${SRC_ERR[s]}" "$S_ERR"; ui::push; }
}

# ui::details X Y W H TALL — no scroll; the right dock (TALL) wraps, the bottom one clips
ui::details() {
  local -i x=$1 y=$2 w=$3 h=$4 tall=$5 k n iw=w-2 ih=h-2
  (( w >= 2 && h >= 2 )) || return 0
  ui::panel "$x" "$y" "$w" "$h" Details 0; tui::block_title "$x" "$y" "$w"
  local dkey="d|$A_FOCUS|$A_SSEL|${PK_VIS[A_SEL]-}|$PK_VIS_N|$tall|$iw|$(( PK_NOW / 60 ))|${SRC_ON[*]}"
  if [[ -n ${UI_DN[$dkey]-} ]]; then
    UI_LC=("${UI_DC[@]}") UI_LS=("${UI_DS[@]}") UI_LW=("${UI_DW[@]}")
    (( 1 ))
  else
  ui::lines_reset
  if [[ $A_FOCUS == sidebar ]]; then ui::source_lines
  elif (( PK_VIS_N > 0 )); then ui::package_lines "${PK_VIS[A_SEL]}" "$tall"
  else tui::ln; tui::ln_add " Nothing selected." "$S_MUTED"; ui::push; fi
  if (( tall )); then ui::wrap_lines "$iw"; fi
  UI_DN=([$dkey]=1) UI_DC=("${UI_LC[@]}") UI_DS=("${UI_LS[@]}") UI_DW=("${UI_LW[@]}")
  fi
  n=${#UI_LC[@]}
  for ((k = 0; k < n && k < ih; k++)); do
    TUI_LC=${UI_LC[k]} TUI_LS=${UI_LS[k]} TUI_LW=${UI_LW[k]}
    tui::ln_put $((x + 1)) $((y + 1 + k)) "$iw"
  done
}

# ui::wrap_lines W — word-wrap UI_LC/UI_LS/UI_LW in place at W columns (Paragraph
# Wrap{trim:false}, approximated: break after the last space that fits, else hard).
ui::wrap_lines() {
  local -i w=$1 k cut j
  local -a oc=() os=() ow=()
  local c s
  for ((k = 0; k < ${#UI_LC[@]}; k++)); do
    c=${UI_LC[k]} s=${UI_LS[k]}
    local -i lw=${UI_LW[k]}
    while (( lw > w )); do
      cut=0
      for ((j = w; j > 0; j--)); do [[ ${c:j*4:4} == $' \1\1\1' ]] && { cut=j; break; }; done
      if (( cut == 0 )); then cut=w; [[ ${c:cut*4:4} == "$TUI_P" ]] && cut+=-1; oc+=("${c:0:cut*4}") os+=("${s:0:cut*2}") ow+=($cut)
        c=${c:cut*4} s=${s:cut*2} lw+=-cut
      else oc+=("${c:0:cut*4}") os+=("${s:0:cut*2}") ow+=($cut)
        c=${c:(cut+1)*4} s=${s:(cut+1)*2} lw+=-cut-1
      fi
    done
    oc+=("$c") os+=("$s") ow+=($lw)
  done
  UI_LC=("${oc[@]}") UI_LS=("${os[@]}") UI_LW=("${ow[@]}")
}

# ---- footer ------------------------------------------------------------------

ui::footer() {
  local -i W=$1 y=$2 compact=$3 lw used=0 room cw k
  local -a keys labels
  tui::ln
  if [[ -n $A_TOAST ]]; then
    case $A_TOAST_KIND in ok) tui::ln_add " $A_TOAST" "$S_OK" ;; error) tui::ln_add " $A_TOAST" "$S_ERR" ;; *) tui::ln_add " $A_TOAST" "$S_WARN" ;; esac
  elif (( ! compact )); then
    if (( PK_VIS_N == 0 )); then tui::ln_add " 0 of 0"; else tui::ln_add " $((A_SEL + 1)) of $PK_VIS_N"; fi
    tui::ln_add " $G_DOT sort ${A_SORT[$A_VIEW]} $G_DOT $A_VIEW" "$S_MUTED"
  fi
  lw=TUI_LW; (( lw > W )) && lw=W
  tui::ln_put 0 "$y" "$W"
  (( compact )) && return 0
  case $A_FOCUS in
    filter) keys=(enter esc "$G_UPDOWN") labels=(keep clear move) ;;
    sidebar) keys=(space enter a tab '?') labels=(toggle "only this" all back help) ;;
    *) keys=('?' / x u n d s r q) labels=(help filter remove upgrade recent diff sort refresh quit) ;;
  esac
  room=W-lw-3; (( room < 0 )) && room=0
  tui::ln
  for ((k = 0; k < ${#keys[@]}; k++)); do
    ui::w "${keys[k]}"; cw=REPLY+2+1+${#labels[k]}+2
    (( used + cw > room )) && break
    ui::keycap "${keys[k]}"; tui::ln_add " ${labels[k]}  " "$S_MUTED"
    used+=cw
  done
  (( used > 0 )) && tui::ln_put $((W - used)) "$y" "$used"
  return 0
}

# ---- help overlay --------------------------------------------------------------

ui::help() {
  local -i W=$1 H=$2 rows=19 hw hh hx hy ix iy iw ih k lw2
  hw=84 hh=rows+5
  (( hw > W )) && hw=W; (( hh > H )) && hh=H
  hx=(W-hw)/2 hy=(H-hh)/2
  tui::fill "$hx" "$hy" "$hw" "$hh"
  ui::panel "$hx" "$hy" "$hw" "$hh" Keys 1; tui::block_title "$hx" "$hy" "$hw"
  tui::ln; tui::ln_add " any key closes " "$S_MUTED"; tui::block_title "$hx" $((hy + hh - 1)) "$hw" right
  ix=hx+1 iy=hy+1 iw=hw-2 ih=hh-2
  tui::split "$ih" M0 L1 L2
  local -i ch=${TUI_SPLIT[1]} fy=iy+${TUI_SPLIT[4]}
  tui::split "$iw" P50 P50
  local -i lx=ix lw=${TUI_SPLIT[1]} rx=ix+${TUI_SPLIT[2]} rw=${TUI_SPLIT[3]}
  local -a L=(
    "H Move" "R j k $G_DOWN $G_UP|down, up" "R g G|first, last" "R PgDn PgUp|page" "R ^d ^u|half a page"
    "R Enter|show or hide details" "-" "H Find" "R /|filter by name or command"
    "R Esc|clear filter, back to all" "R $G_UP $G_DOWN|move while typing" "R s  o|next sort key, reverse it"
    "-" "H Sources" "R 1-9 0|toggle the nth source" "R Tab $G_LEFT|focus the list"
    "R Space|toggle the focused source" "R Enter|only the focused source" "R a  S|all on, hide the list")
  local -a R=(
    "H Views" "R n  N|recent, cycle its window" "R d|diff since newest snapshot" "R Esc|back to all"
    "R D|duplicate commands" "R [ ]|previous, next view" "-" "H Copy to the clipboard"
    "R x|remove command" "R u|upgrade command" "R i|info command" "R y  Y|path, name" "-"
    "H Other" "R r|refresh from pkgs" "R w|write a snapshot" "R ?|this help" "R q|quit")
  for ((k = 0; k < ch; k++)); do
    ui::help_row "${L[k]-}"; tui::ln_put "$lx" $((iy + k)) "$lw"
    ui::help_row "${R[k]-}"; tui::ln_put "$rx" $((iy + k)) "$rw"
  done
  tui::ln; tui::ln_add " The copy keys put a command on the clipboard. Nothing is ever run." "$S_MUTED"
  tui::ln_put "$ix" "$fy" "$iw"
  ui::tilde "$A_PKGS_BIN"; local pb=${REPLY:-$G_NONE}
  tui::ln
  tui::ln_add " clipboard " "$S_MUTED"; tui::ln_add "$A_CLIP_NAME"; tui::ln_add "  "
  tui::ln_add " pkgs " "$S_MUTED"; tui::ln_add "$pb"; tui::ln_add "  "
  tui::ln_add " pkgs-tui " "$S_MUTED"; tui::ln_add "$A_VERSION"; tui::ln_add "  "
  tui::ln_put "$ix" $((fy + 1)) "$iw"
}

ui::help_row() { # "H text" | "R keys|what" | "-" | '' -> current line
  tui::ln
  case $1 in
    H\ *) tui::ln_add " ${1:2}" "$S_HEADER" ;;
    R\ *) local r=${1:2} k; printf -v k '  %-11s' "${r%%|*}"
          # keys holding multi-byte glyphs pad by bytes under LC_ALL=C: pad by width instead
          if [[ ${r%%|*} == *[$'\x80'-$'\xff']* ]]; then ui::w "${r%%|*}"; printf -v k '  %s%*s' "${r%%|*}" $((11 - REPLY > 0 ? 11 - REPLY : 0)) ''; fi
          tui::ln_add "$k" "$S_ACCB"; tui::ln_add "${r#*|}" ;;
  esac
}
