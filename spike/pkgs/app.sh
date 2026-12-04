#!/usr/bin/env bash
# pkgs/app.sh — app state and key handling (a subset of tui-rust/src/app.rs).
# Pure logic: no terminal I/O except the clipboard hook. Source after model.sh.

declare -ga A_WINDOWS=(1h 24h 7d 30d all) A_WINSECS=(3600 86400 604800 2592000 999999999999)

# app::init — after the model is loaded
app::init() {
  A_VIEW=all A_FOCUS=table A_OVERLAY=none A_FILTER='' A_LIVE=done A_WINDOW=7d
  A_TOAST='' A_TOAST_KIND='' A_SORTED='' A_CLIP_NAME=${A_CLIP_NAME:-osc52}
  declare -gi A_SEL=0 A_OFF=0 A_PAGE=1 A_SSEL=0 A_SIDEBAR=1 A_DETAILS=1 A_COMPACT=0 A_QUIT=0
  declare -gi A_TOUCHED=0 A_SELPKG=-1 A_CNT_ALL=0 A_CNT_RECENT=0 A_VIEW_TOTAL=0 A_TOAST_UNTIL=0
  declare -gA A_SORT=([all]=name [recent]=installed) A_REV=([all]=0 [recent]=0) A_SRCROWS=()
  declare -gA A_WNAME=() A_WVER=() A_WSRC=()
  declare -gA SRC_ON 2>/dev/null
  PK_WINDOW=604800
  local -i i
  local id
  for id in "${SRC_ID[@]}"; do SRC_ON[$id]=${SRC_ON[$id]:-1}; done
  # per-row widths, once: the column solver runs over every visible row each frame
  for ((i = 0; i < PK_N; i++)); do
    A_SRCROWS[${PK_SRC[i]}]=$(( ${A_SRCROWS[${PK_SRC[i]}]:-0} + 1 ))
    A_WSRC[$i]=${#PK_SRC[i]}
    if [[ ${PK_NAME[i]} == *[$'\x80'-$'\xff']* ]]; then tui::cells "${PK_NAME[i]}"; A_WNAME[$i]=$REPLY_W
    else A_WNAME[$i]=${#PK_NAME[i]}; fi
    if (( ! PK_HASVER[i] )); then A_WVER[$i]=1
    elif [[ ${PK_VER[i]} == *[$'\x80'-$'\xff']* ]]; then tui::cells "${PK_VER[i]}"; A_WVER[$i]=$REPLY_W
    else A_WVER[$i]=${#PK_VER[i]}; fi
  done
}

# app::rebuild — sort (only when the key changed), filter, keep the selection
app::rebuild() {
  local key=${A_SORT[$A_VIEW]} rev=${A_REV[$A_VIEW]}
  if [[ $A_SORTED != "$key$rev" ]]; then pk::sort "$key" "$rev"; A_SORTED=$key$rev; fi
  pk::filter "$A_FILTER" "$A_VIEW"
  ui::colmax
  A_CNT_ALL=PK_CNT_ALL A_CNT_RECENT=PK_CNT_RECENT
  if [[ $A_VIEW == recent ]]; then A_VIEW_TOTAL=PK_CNT_RECENT; else A_VIEW_TOTAL=PK_CNT_ALL; fi
  if (( A_TOUCHED && A_SELPKG >= 0 && PK_VIS_N > 0 )); then
    local s=" ${PK_VIS[*]} " pre
    if [[ $s == *" $A_SELPKG "* ]]; then          # position by string search, not a loop
      pre=${s%% "$A_SELPKG" *}; pre=${pre//[^ ]/}; A_SEL=${#pre}-1
    fi
  else
    A_SEL=0
  fi
  (( A_SEL >= PK_VIS_N )) && A_SEL=PK_VIS_N-1
  (( A_SEL < 0 )) && A_SEL=0
  return 0
}

app::move_by() {
  (( PK_VIS_N > 0 )) || return 0
  A_SEL+=$1
  (( A_SEL >= PK_VIS_N )) && A_SEL=PK_VIS_N-1
  (( A_SEL < 0 )) && A_SEL=0
  A_TOUCHED=1 A_SELPKG=${PK_VIS[A_SEL]}
}
app::select() { A_SEL=$1; app::move_by 0; }

app::say() { # KIND TEXT
  A_TOAST_KIND=$1 A_TOAST=$2
  A_TOAST_UNTIL=$(( ${EPOCHREALTIME/./} / 1000 + 3000 ))
}
app::tick() {
  [[ -n $A_TOAST ]] && (( ${EPOCHREALTIME/./} / 1000 >= A_TOAST_UNTIL )) && A_TOAST=''
  return 0
}

app::set_view() {
  [[ $A_VIEW == "$1" ]] && return 0
  A_VIEW=$1 A_TOUCHED=0 A_OFF=0
  app::rebuild
}

app::is_char() {
  [[ ${#1} == 1 && $1 == [[:print:]] ]] && return 0
  [[ ${#1} -ge 2 && ${#1} -le 4 && $1 == [$'\xc2'-$'\xf4']* ]]
}

app::on_key() {
  local k=$1
  [[ $k == C-c ]] && { A_QUIT=1; return 0; }
  if [[ $A_OVERLAY != none ]]; then A_OVERLAY=none; return 0; fi
  case $A_FOCUS in
    filter) app::key_filter "$k" ;;
    sidebar) app::key_sidebar "$k" ;;
    *) app::key_table "$k" ;;
  esac
  return 0
}

app::set_filter() { A_FILTER=$1; app::rebuild; }

app::key_filter() {
  local f=$A_FILTER pre
  case $1 in
    esc) A_FOCUS=table; app::set_filter '' ;;
    enter | tab) A_FOCUS=table ;;
    backspace)
      while [[ $f == *[$'\x80'-$'\xbf'] ]]; do f=${f%?}; done   # a whole UTF-8 character
      app::set_filter "${f%?}" ;;
    C-u) app::set_filter '' ;;
    C-w)
      f=${f%"${f##*[![:space:]]}"}
      if [[ $f == *[[:space:]_-]* ]]; then pre=${f%[[:space:]_-]*}; f=${f:0:${#pre}+1}; else f=''; fi
      app::set_filter "$f" ;;
    down | C-n) app::move_by 1 ;;
    up | C-p) app::move_by -1 ;;
    pgdn) app::move_by "$A_PAGE" ;;
    pgup) app::move_by "-$A_PAGE" ;;
    *) app::is_char "$1" && app::set_filter "$f$1" ;;
  esac
}

app::key_table() {
  case $1 in
    C-d) app::move_by $(( A_PAGE / 2 > 0 ? A_PAGE / 2 : 1 )) ;;
    C-u) app::move_by $(( A_PAGE / 2 > 0 ? -A_PAGE / 2 : -1 )) ;;
    C-n | down | j) app::move_by 1 ;;
    C-p | up | k) app::move_by -1 ;;
    home | g) app::select 0 ;;
    end | G) app::select $(( PK_VIS_N - 1 )) ;;
    pgdn) app::move_by "$A_PAGE" ;;
    pgup) app::move_by "-$A_PAGE" ;;
    enter) A_DETAILS=!A_DETAILS ;;
    tab | left | h)
      if (( A_COMPACT )); then app::say info "no room for the sources list at this size"
      else A_SIDEBAR=1 A_FOCUS=sidebar; fi ;;
    esc)
      if [[ $A_VIEW != all ]]; then app::set_view all
      elif [[ -n $A_FILTER ]]; then app::set_filter ''; fi ;;
    x) app::copy remove ;; u) app::copy upgrade ;; i) app::copy info ;;
    y) app::copy path ;; Y) app::copy name ;;
    C-*) ;;
    *) app::key_common "$1" ;;
  esac
}

app::key_sidebar() {
  local id
  case $1 in
    tab | right | esc | l) A_FOCUS=table ;;
    down | j) (( A_SSEL < SRC_N - 1 )) && A_SSEL+=1 ;;
    up | k) (( A_SSEL > 0 )) && A_SSEL+=-1 ;;
    home | g) A_SSEL=0 ;;
    end | G) A_SSEL=SRC_N-1 ;;
    ' ') id=${SRC_ID[A_SSEL]}; SRC_ON[$id]=$(( ! ${SRC_ON[$id]} )); app::rebuild ;;
    enter) app::solo "$A_SSEL" ;;
    C-*) ;;
    *) app::key_common "$1" ;;
  esac
}

# app::solo N — show only source N; on the lone shown source, show all again
app::solo() {
  local id on=0 me=${SRC_ID[$1]}
  for id in "${SRC_ID[@]}"; do (( SRC_ON[$id] )) && on+=1; done
  if (( on == 1 && SRC_ON[$me] )); then
    for id in "${SRC_ID[@]}"; do SRC_ON[$id]=1; done
  else
    for id in "${SRC_ID[@]}"; do SRC_ON[$id]=0; done; SRC_ON[$me]=1
  fi
  app::rebuild
}

app::key_common() {
  local id
  local -i n k
  case $1 in
    q) A_QUIT=1 ;;
    '?') A_OVERLAY=help ;;
    /) A_FOCUS=filter ;;
    s)
      case ${A_SORT[$A_VIEW]} in
        name) A_SORT[$A_VIEW]=installed ;; installed) A_SORT[$A_VIEW]=source ;;
        source) A_SORT[$A_VIEW]=version ;; *) A_SORT[$A_VIEW]=name ;;
      esac
      A_REV[$A_VIEW]=0; app::rebuild ;;
    o) A_REV[$A_VIEW]=$(( ! A_REV[$A_VIEW] )); app::rebuild ;;
    S) A_SIDEBAR=!A_SIDEBAR; (( A_SIDEBAR )) || { [[ $A_FOCUS == sidebar ]] && A_FOCUS=table; } ;;
    n) app::set_view recent ;;
    N)
      for ((k = 0; k < ${#A_WINDOWS[@]}; k++)); do [[ ${A_WINDOWS[k]} == "$A_WINDOW" ]] && break; done
      k=(k+1)%${#A_WINDOWS[@]}
      A_WINDOW=${A_WINDOWS[k]} PK_WINDOW=${A_WINSECS[k]}
      if [[ $A_VIEW == recent ]]; then app::rebuild; else app::set_view recent; fi ;;
    ']' | '[') if [[ $A_VIEW == all ]]; then app::set_view recent; else app::set_view all; fi ;;
    a) for id in "${SRC_ID[@]}"; do SRC_ON[$id]=1; done; app::rebuild ;;
    [0-9])
      n=$1; (( n == 0 )) && n=10
      if (( n <= SRC_N )); then id=${SRC_ID[n-1]}; SRC_ON[$id]=$(( ! SRC_ON[$id] )); app::rebuild; fi ;;
    d | D | r | w) app::say info "not in the bash spike: $1" ;;
  esac
}

# app::copy remove|upgrade|info|path|name — via the hook A_CLIP_FN (default OSC 52)
app::copy() {
  (( PK_VIS_N > 0 )) || return 0
  local -i i=${PK_VIS[A_SEL]}
  local text thing
  case $1 in
    remove) text=${PK_RM[i]} thing="remove command" ;;
    upgrade) text=${PK_UP[i]} thing="upgrade command" ;;
    info) text=${PK_INFO[i]} thing="info command" ;;
    path) text=${PK_PATH[i]} thing=path ;;
    name) text=${PK_NAME[i]} ;;
  esac
  if [[ -z $text ]]; then app::say info "no $thing for ${PK_NAME[i]} (${PK_SRC[i]})"; return 0; fi
  if [[ $text == *$'\xef\xbf\xbd'* ]]; then
    app::say error "not copied: the text holds bytes that are not UTF-8"; return 0
  fi
  "${A_CLIP_FN:-tui::osc52}" "$text"
  app::say ok "copied: $text"
}
