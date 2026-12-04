# fff study: results

Source: prior-art/fff/fff (rev 6f2dc6f). Items marked verified (read) or inferred.

## Header
fff 2.2 (line 1084). README line 51: `bash 3.2+`. Single bash script, 1145 lines. Tests below run on bash 5.2.21.

## 1. Terminal setup / restore

- [verified] setup_terminal, fff:37: `printf '\e[?1049h\e[?7l\e[?25l\e[2J\e[1;%sr' "$max_items"` = alt screen on, autowrap off, cursor hidden, clear, scroll region rows 1..LINES-3. Then fff:40 `stty -echo` (only -echo; NOT -icanon, NOT raw).
- [verified] reset_terminal, fff:51: `printf '\e[?7h\e[?25h\e[2J\e[;r\e[?1049l'` then fff:54 `stty echo`. Hardcodes `stty echo`, does not save/restore prior `stty -g`.
- [verified] Traps: only two. fff:1124 `trap 'reset_terminal' EXIT`; fff:1127 `trap 'get_term_size; redraw' WINCH`. No INT, TERM, HUP, TSTP, CONT, QUIT trap (grep `trap|SIGCONT|TSTP|CONT|kill` = only those 2 lines).
- [verified, tested] Ctrl-C: no INT trap, but bash runs the EXIT trap on SIGINT death. Test: `timeout -s INT 1 bash t1.sh` printed EXIT_TRAP_RAN (rc=124). So EXIT trap covers INT. README:171 documents "Ctrl+C: exit without 'cd'".
- [verified] Suspend (Ctrl-Z / SIGCONT): nothing. No TSTP/CONT handling anywhere. `stty -echo` leaves ISIG on, so Ctrl-Z reaches the process (inferred: default stop; then fg returns into alt screen with no redraw and no setup re-apply; not tested on a pty).
- [verified] Shell-out pattern (editor, shell, paste): reset_terminal -> run child -> setup_terminal -> redraw. fff:610-614 (`clear_screen; reset_terminal; "${VISUAL:-${EDITOR:-vi}}" "$1"; setup_terminal; redraw`); fff:872-880 (shell); fff:911-919 (paste, with extra `stty echo` / `stty -echo` around child at 913, 916); fff:583 (bulk_rename ends `setup_terminal`).
- [verified] Window title: fff:195 `printf '\e]2;fff: %s\e'\\ "$PWD"` (OSC 2, ST-terminated by `\e\`).
- [verified] Cursor save/restore uses DECSC/DECRC `\e7`/`\e8`, comment fff:166 "more widely supported than \e[s". Used fff:177 (status line), fff:635/739 (cmd_line).
- [verified] No bracketed paste (?2004), no focus events (?1004), no kitty keyboard, no ?2026 (grep for 1000/1006/2004/2026 found nothing).

## 2. Key input

- [verified] Main loop, fff:1137-1142: `for ((;;)); { read "${read_flags[@]}" -srn 1 && key "$REPLY"; [[ -t 1 ]] || exit 1; }`. One char per read; `-s` silent, `-r` raw, `-n 1`. read_flags=(-t 0.05) on bash>3 (fff:1106-1107). No IFS= prefix in main loop (so a space/tab read could be stripped? inferred; cmd_line at fff:639 does use `IFS= read -rsn 1`).
- [verified] Why -t 0.05: fff:1098-1105 comment: bash 5 / some 4 do not let SIGWINCH interrupt `read`; trap only runs after read returns, so a 50 ms timeout is added to make WINCH handled promptly. Cites fff issue #48. Cost: 20 wakeups/s idle (the loop re-runs `[[ -t 1 ]]` each tick).
- [verified] Escape parsing, key() fff:742-752:
  `[[ $1 == $'\e' ]] && { read "${read_flags[@]}" -rsn 2; [[ ${1}${REPLY} == $'\e\e['* ]] && read "${read_flags[@]}" -rsn 1 _; local special_key=${1}${REPLY}; }`
  i.e. after ESC, read exactly 2 more bytes with 50 ms timeout. Matches `\e[A..D` and `\eOA..D` (cases fff:760-762, 772-775, 791-792, 808-809). `\e\e[X` (alt+arrow) consumes one extra byte.
- [verified, tested] ESC ambiguity: handled only by the 50 ms timeout on the follow-up read. Lone ESC: follow-up read returns REPLY='' rc=142 (timeout; tested `(printf '\e'; sleep 1) | read -t 0.05 -rsn 2`), special_key=`\e`, matches no case, silently ignored. Inside cmd_line, ESC (fff:669-673) does `read -rsn 2` then cancels.
- [verified, tested] Longer sequences leak. `\e[1;5C` (Ctrl-Right): first read -n2 gives `[1`, the next main-loop read yields `;`, then `5`, `C` are delivered as ordinary keys (tested: REPLY=`[1`, next=`;`). Only 3-byte sequences are supported. No Home/End/PgUp/PgDn/Delete/F-keys. `\e[3~` would also leak `~`.
- [verified] No mouse support (no ?1000/?1002/?1006).
- [verified] Backspace matched as both `$'\177'` and `$'\b'` (fff:773-774). Enter = empty REPLY (`$FFF_KEY_CHILD3:=""`, fff:761), because `read -n 1` of newline returns empty.
- [verified] Key bindings are case patterns built from `${VAR:=default}` expansions (fff:759-762 etc.), so user remapping is free, but the patterns are re-evaluated per keypress.
- [verified, tested] Locale: `read -n 1` reads a char in UTF-8 locale but a byte in LC_ALL=C (tested: é -> `$'\303'` under C, `é` under C.UTF-8). fff does not set LC_ALL.
- [verified] Prompt line reading, cmd_line fff:639: `IFS= read -rsn 1 -p $'\r\e[K'"${1}${cmd_reply}" read_reply` -- redraws the prompt (via read -p) on every key. `-p` only prints when stdin is a terminal.
- [verified] Blocking waits for keypress use `read -ern 1` (fff:437, 992) -- `-e` (readline) with -n 1; no timeout.

## 3. Redraw strategy

- [verified] redraw() fff:449-460: `clear_screen; draw_dir; status_line`. clear_screen is a full-list clear, then every visible row is reprinted. No back buffer, no diff.
- [verified] clear_screen fff:65: `printf '\e[%sH\e[9999C\e[1J%b\e[1;%sr' "$((LINES-2))" "${TMUX:+\e[2J}" "$max_items"` -- cursor to bottom of scroll area, far right, ED1 (clear from cursor to top-left), extra `\e[2J` only under tmux, then re-set scroll region (comment fff:63: clearing resets the scroll region).
- [verified] Incremental path for single-step cursor moves: scroll down (fff:793-801) reprints 2 lines (`print_line "$((scroll-1))"; printf '\n'; print_line "$scroll"; status_line`); scroll up (fff:812-826) reprints 2 lines and uses `\e[L` (insert line, relies on the scroll region) when at top row else `\e[A`. Relies on tracked `y` cursor row and on terminal scrolling via `\n` at the bottom of the scroll region. This is the only partial-redraw logic.
- [verified] Flicker avoidance: none beyond the above. No synchronised update; the clear precedes the draw so flicker is possible on full redraws. Output is not batched into a single write: draw_dir (fff:349-355) calls `printf` once per line plus one for each `\n`, plus print_line's own printf (fff:306), so ~2N+ writes per full redraw. Each `print_line` begins and ends with `\r` and ends `\e[m`.
- [verified] Line wrap disabled (`?7l`, fff:37) so long names don't wrap; names are not truncated by fff (inferred: terminal clips at the right edge because autowrap is off).
- [verified] Status line uses `%*s` with "$COLUMNS" blanks (fff:177-181) to paint a full-width background instead of `\e[K` (comment fff:169-171: fixes issues in `screen`). Placed on row LINES-1 (outside scroll region), cmd line on row LINES.
- [verified] Search: each keypress rebuilds the list by glob and calls full `redraw` (fff:720-725).

## 4. Size detection / resize

- [verified] get_term_size fff:98: `read -r LINES COLUMNS < <(stty size)` -- one process substitution (fork + exec stty) per call; comment fff:96-97 "can't be done reliably across all bash versions in pure bash". Then `((max_items=LINES-3))` (fff:101). No `checkwinsize`/`(:;:)` anywhere (grep checkwinsize = none).
- [verified] Resize: `trap 'get_term_size; redraw' WINCH` (fff:1127). Scroll position kept; `redraw` repaints (scroll region re-set inside clear_screen via max_items). Combined with the 50 ms read timeout (see 2). Note: draw_dir recomputes the window from `scroll`, so shrinking works; no explicit clamp of `y`.
- [verified] Initial size fetched at fff:1130, before setup_terminal (fff:1133), so setup uses max_items.
- [verified] LINES/COLUMNS are plain assigned variables here (not from bash's own checkwinsize).

## 5. Performance tricks

- [verified] Directory listing via glob into arrays, no `ls`: `for item in "$PWD"/*; do ... dirs+=(...) ... files+=(...)` (fff:200-214), `shopt -s nocaseglob nullglob` (fff:1121), dotglob toggle through `shopt -s/-u` (fff:851). Search = glob `"$PWD"/*"$cmd_reply"*` (fff:720). Tab completion via `compgen -G` (fff:659).
- [verified] String ops with parameter expansion, no sed/awk/basename: `${list[$1]##*/}`, `${file_name##*.}`, `${PWD%/*}`, `${var//[^[:print:]]/^[}` (fff:228-229, 304, 783). `${FFF_FILE_FORMAT/'%f'*}` splitting (fff:77-78).
- [verified] Colour lookup via indirect expansion `${!file_ext:-${fi:-37}}` (fff:277, 286) with LS_COLORS pre-parsed into per-extension variables by `export "${ls_cols[@]}"` (fff:143; comment fff:140-142: `declare -g` unavailable in bash 3). Regex match with `BASH_REMATCH` (fff:272-275).
- [verified] Arithmetic only through `(( ))` (no `expr`/`let`). Toggle idiom `shopt_flags[((a=${a:=$FFF_HIDDEN}>0?0:++a))]` (fff:851).
- [verified] `printf %b` used to expand a colour string built with `\\e[...m` (fff:239-306), an extra pass per line.
- [verified] Per-line file-type tests (`-d -b -c -x -h -p -S -e`) on every draw (fff:238-267): up to ~8 stat() calls per visible row per redraw, no caching.
- [verified] `printf -v` is NOT used anywhere (grep -> none). `$(...)` subshells only in non-hot paths: fff:22, 154 (`file` per image/open), 367, 401. Hot paths free of `$(…)`; the one per-resize fork is `< <(stty size)` (fff:98). Single-line `tty` via `$(tty)` at fff:367 only in draw_img.
- [verified] Loop style `for ((;;)); { ...; }` and `for (( ... )); { }` (brace body) used throughout.
- [verified] `read -ra` with `IFS=` for splitting (fff:114, 552, 659).

## 6. What would break our design / do not copy

- [verified] Do not copy `stty -echo` alone + hardcoded `stty echo` restore (fff:40, 54): leaves canonical mode on (keys arrive only after Enter unless `read -n 1` switches the tty itself; bash's read -n/-N does set the tty to non-canonical for the duration, hence fff works), but any key typed between reads is echoed. We already use `-echo -icanon`; also save `stty -g` and restore it exactly.
- [verified] No INT/TERM/HUP/TSTP/CONT handling beyond EXIT (see 1). Ctrl-Z leaves the terminal in alt screen, echo off, no redraw on `fg` (inferred). We need TSTP -> restore + `kill -STOP $$`, CONT -> re-setup + full repaint.
- [verified] Per-line printf and `\n`-driven scrolling with scroll region + `\e[L` (fff:810-826): incompatible with an immediate-mode back buffer plus single write plus row diff. It assumes terminal-side scrolling state (`y` counter). Do not copy.
- [verified] `read -t 0.05` polling loop (fff:1107): 20 wakeups/s idle. Needed because bash's `read` is not interrupted by WINCH (fff:1098-1105). Our alternative (inferred, not from fff): the same constraint applies to us; a shorter or longer timeout is a trade-off, but the issue is real and confirmed by their comment. Because `read -t` timeout returns rc>128, loop must tolerate it (fff uses `&&`).
- [verified] Escape parsing reads a fixed 2 bytes after ESC (fff:745): breaks on CSI with parameters/modifiers (`\e[1;5C`, `\e[3~`, `\e[5~`), SS3 forms longer than 3 bytes, and mouse/bracketed-paste. Leaks the remainder as keypresses (tested). Do not copy; read until CSI final byte (0x40-0x7E).
- [verified] ESC handling relies on the timeout being 50 ms for the follow-up read; over ssh/slow links a real arrow sequence split across packets can be misread as lone ESC (inferred from the design; not tested).
- [verified] `$(stty size)`-style size via process substitution (fff:98) costs a fork per resize; we know the `checkwinsize` approach. Note fff has `stty size` returning "rows cols" read into LINES COLUMNS, which clobbers bash's own variables (fine only if checkwinsize is not also on).
- [verified] No synchronised update, no batching: do not copy flicker characteristics.
- [verified] Locale unset: `read -n 1` is char-wise under UTF-8 (tested), byte-wise under LC_ALL=C. For our LC_ALL=C design, multibyte keys arrive as individual bytes; the key reader must reassemble UTF-8 itself (inferred from the tested behaviour).
- [verified] Hardcoded cursor-save `\e7/\e8` (fff:177, 635, 739) are fine to reuse; our diff renderer need not use them.
- [verified] Reusable good ideas: (a) EXIT trap for restore (works for INT, tested); (b) reset -> run child -> setup -> full redraw pattern for shell-outs; (c) `%*s` full-width painting for background colour on screen/tmux rather than `\e[K` (fff:169-171); (d) extra `\e[2J` under tmux (fff:65-66); (e) disable autowrap `?7l` (fff:37); (f) `\e[?25l` hide cursor, re-show only for prompt input (fff:635, 717, 739).
