# pkgs Ratatui TUI feature inventory (verified items appended as confirmed)

Source root: {pkgs-root} (tui-rust/)

## 10. Crates (Cargo.toml:16-22, verified)
- ratatui 0.30 (TUI; Cargo.toml:17; crossterm comes via ratatui default features - inferred, not in Cargo.toml; check usage in main.rs)
- serde 1 +derive (:18), serde_json 1 (:19): JSON/JSONL parse
- lexopt 0.3 (:20): CLI arg parse
- toml 1 (:21): state.toml persistence
- unicode-width 0.2 (:22): display width
- edition 2024; release profile opt 3, thin LTO, codegen-units 1, strip (:24-28)
- No async runtime, no regex, no fuzzy crate, no clipboard crate (all hand-written: fuzzy.rs, clipboard.rs)

## SPEC-tui.md highlights (verified, 304 lines)
- Purpose: browse pkgs inventory, copy remove/upgrade cmds to clipboard, never runs pkg manager (SPEC-tui.md:14-22, 286-287)
- Data: `pkgs list --cached --json` (cache, exit 3 = none) + `pkgs list --jsonl` stream with events start/source/end (:46-53); cache child spawned before UI framework import (:56-59)
- Layout ASCII mock :90-116: header block, filter bar, sources sidebar (left ~16 cols), table, details pane (below table), status bar. Min terminal 80x24; below, sidebar+details collapse (:145-146)
- Views all/recent/diff/dups/help (:150-156)
- Fuzzy: case-insens subsequence over name + bins[]; rank exact>prefix>substring>subsequence (:166-171)
- Sort cycle name>installed>source>version (:176-183); state persisted $XDG_STATE_HOME/pkgs-tui/state.toml (:179)
- Keys: j/k/arrows/g/G/PgUp/PgDn/Enter (:184), / filter, Esc, Enter, 1-9, Tab, Left/Right, Space, a (:166-175); actions x u i y Y w (:193-200); w has `Write snapshot? [y/N]` prompt (:200)
- Toast fades after 3 s (:141-142)
- Clipboard order: clip.exe, wl-copy, xclip/xsel, OSC 52 (:212-219)
- CLI: --pkgs-bin --clipboard --no-cache --source --view --since --ascii QUERY --version (:225-228); exit 0/1/4 (:233-234)
- NFR (:238-245): first frame <=100ms (not met: 165-184ms cache read, :240); filter keystroke->redraw <=16ms @2000 rows (:241); <=50MB RSS @2000 rows (:242); works in 16-colour, no truecolour dependency (:244); box glyphs + ellipsis, --ascii swaps (:245)
- Tests (:247-282): fake pkgs binary + fixtures, table-driven unit tests, TestBackend golden snapshots, injected clipboard

## ui.rs (1731 lines) part 1: lines 1-900 (verified)
NOTE: spec ASCII mock (SPEC-tui.md:90-116) differs from code. Code has NO ratatui Table/List/Tabs/Scrollbar/Gauge widget. It uses only Block, Clear, Paragraph, Wrap (ui.rs:9) and writes cells directly into the Buffer (buf.set_line/set_span/set_string/set_style).
- Imports: `use ratatui::widgets::{Block, Clear, Paragraph, Wrap}` ui.rs:9; `unicode_width::UnicodeWidthChar` :10
- Consts: MIN_WIDTH 80, MIN_HEIGHT 24 (:25-26); WIDE=150 (details docks right at >=150 cols :27-28, :211); SIDEBAR_WIDTH 24 (:29); GAP 2 (:30)
- Root layout (:188-194): `Layout::vertical([Length(1) header, Length(1) filter, Min(3) body, Length(1) footer])`
- Sidebar split (:199-206): `Layout::horizontal([Length(SIDEBAR_WIDTH), Min(20)])` iff state.sidebar && !compact
- Details split (:210-226): wide (>=150): `horizontal([Min(40), Length(w)])`, w=`(main.width*2/5).clamp(48,72)`; else `vertical([Min(5), Length(h)])`, h=`12.min(main.height-9)`; collapsed when compact
- compact = width<80 || height<24 (:182); <20x5 -> "pkgs-tui: terminal too small" Paragraph (:174-177)
- Too-small / missing-pkgs fullscreen message path (:178-181)
- Overlays drawn last: Help, ConfirmSnapshot (:233-237)
- Panel = `Block::bordered().border_set(self.glyphs.border).border_style(focus? border_focus : border).title(title)` (:147-156) -> border type via custom border Set from Glyphs (unicode vs ascii)
- Title: ` {text} ` bold; accent+bold if focused (:158-165)
- Header (:288-332): NOT a Block. Row of 1 line: brand "pkgs" (header style) at x+1; tabs All/Recent <window>/Diff/Dups each with count, active tab = chip style (:297-328); tab click hit-regions stored in app.hit.tabs (:326); right-aligned freshness (spinner "refreshing d/t", "cached <rel>", "live HH:MM", "pkgs failed") :242-286, via `Line::width()`
- Filter bar (:334-374): 1 line; prompt " / " ; placeholder "filter by name or command" (muted); right-aligned "N of M packages|copies"; real terminal cursor set via `frame.set_cursor_position` when focused (:370-373)
- Sidebar (:378-452): `Block` panel title "Sources"; rows: hint digit (1-9, 0 for 10th :392-396), checkbox glyph, source id truncated, count, state glyph (done/pending-spinner/error/unavailable/stale/disabled "off") :402-429; selected row = `buf.set_style(..., t.selected())` only when sidebar focused (:448-450)
- Table (:534-580): Block panel with title_top (title) + `.title_top(sort_title)` right-aligned `Line::right_aligned()` (:531, :537) + optional `.title_bottom` warning notes for diff view (:538-540). Inside: 1-line header + body. Manual scroll offset logic keeps sel in window (:549-558). `app.page = h` for PgUp/PgDn.
- Custom scrollbar (:582-600): drawn manually in last column when len > h; thumb=(h*h/len).clamp(1,h); glyph thumb (accent) / track (border style)
- Column widths computed by hand (:694-775): name 4..min clamp(6,34); source clamp(8,10); version clamp(9,16); when=11 (24 in Recent view if w>=88 :750); path = rest if avail >= name+12 else 0 (dropped). Diff view: version col dropped, change col computed (:731-748)
- Column header with sort arrow glyph asc/desc (:797-812); headers NAME VERSION SOURCE INSTALLED|CHANGE PATH (:818-856)
- Empty states (:609-692): centered Paragraph lines (`Paragraph::new(lines).centered()` :606), spinner busy line, many specific messages (every source unchecked; no snapshot yet; Nothing changed since X; dups messages; "Nothing installed in the last <w>. Press N to widen"; "No package matches “q”")
- Row rendering: cursor glyph `g.cursor` in accent for selected, 2 spaces otherwise (:883-887); base style stale()/dimmed()/text() (:873-879); name bold unless quiet; fuzzy hit positions highlighted via Cell::push_marked (:55-64, :893-895) styled `t.matched()`; dup marker after name `g.dup_hidden` in warn style (:899-900)
- `Cell` struct (:38-116): Vec<(char, Style)>; spans(w, ellipsis, pad) = truncate right with ellipsis + pad spaces to exactly w cells; width measured on whole string (variation-selector aware, :66-71); won't strand combining mark (:86-89)
- Change-text for diff: glyph + "added v"/"removed v"/"changed before -> after" (:777-795)

## ui.rs part 2: lines 900-1330 (verified)
- Package row cells: NAME (bold unless quiet; fuzzy-match chars styled `matched()` :893-895; dup marker " ◆/◇" appended: dup_hidden warn :900, dup_runs accent :901; when hit was via a bin, appends "  <bin>" with matched chars highlighted :905-914), VERSION (None -> g.none), SOURCE (per-source colour `t.source(&pkg.source)` unless quiet :924), INSTALLED/CHANGE, PATH (`truncate_left(tilde(p, home), cols.path, ellipsis)` :965)
- INSTALLED cell: `relative(app.now, ts)` coloured by `t.recency(recency(...))` :946-948; when col>=22 (Recent view, w>=88) appends absolute_short date muted :949-954
- Diff rows: change colour ok/err/warn for added/removed/changed (:934-938)
- Selected row: full-row `buf.set_style(Rect, t.selected())` (or selected_unfocused() when sidebar focused) :972-979
- Dups view (:991-1098): columns COMMAND(<=28) STATE(10 fixed) SOURCE(<=10) VERSION(<=16) PATH(rest, hidden if <4); command printed only on group's first row, or first visible row of window (:1045-1054); state style runs=ok, shadowed=warn, else muted (:983-989); mark glyph + state text (:1057-1059)
- Details pane content (package_lines :1171-1330): head line (name bold, version accent, source coloured, scope, requested|dependency, optional id) ; installed (absolute + relative, recency colour) ; basis (`mtime:~/path`, tilde-abbrev) ; path ; id ; bins + origin (one line if !tall, separate lines if tall) ; 3 command lines with keycap " x " (remove/upgrade/info) ; duplicates block (`dup_lines` :1125-1169: "◇ cmd runs <path> (src)" then "also src ver path, state") ; extra k:v (separate lines if tall, joined with "·" if not :1310-1328). `tall` = right-dock (>=150 cols)
- Field label format: `format!(" {label:<12}")` muted (:1103)

## ui.rs part 3: lines 1330-1731 (verified)
- Source details (focus=Sidebar swaps details to source_lines :1332-1368): label, id, state text, packages, took ms, shown yes/no, error
- Details widget (:1370-1432): `Paragraph::new(lines).block(panel("Details"))`, `.wrap(Wrap{trim:false})` ONLY when right-docked/wide (:1428-1430); bottom dock is not wrapped (relies on truncation/fit). No scroll offset on details.
- Footer (:1478-1539): 1 line. Left = toast (ok/err/warn colour) | "writing snapshot" spinner | alert | (compact: empty) | "N of M · sort X · view". Right = key hints as keycap " key " + muted label, filled while they fit, most useful first (:1523-1538). Hints depend on focus (Filter: enter/esc/up-down; Sidebar: space/enter/a/tab/?; Table: ? / x u n d [D dups N] s r q) :1436-1476. Compact mode shows no hints.
- Keycap = `format!(" {key} ")` with theme.key() (reverse-video chip) :167-169
- Help overlay (:1543-1643): `centered(area, 84, rows+5)`; `Clear` then bordered Block title "Keys" with title_bottom " any key closes " right_aligned; inner `Layout::vertical([Min(0), Length(1), Length(2)])`; columns `Layout::horizontal([Percentage(50), Percentage(50)])` (:1610-1617); two Paragraphs (no wrap); footer facts: clipboard backend name, pkgs path, version. Key map listed :1558-1598 (see section 5)
- Confirm overlay (:1645-1681): `centered(area, 54, lines+3)`; Clear + Block title "Write snapshot? [y/N]"; body depends on Observation::Run/Cached/Fresh; keycaps y write / n cancel
- Missing-pkgs screen (:1683-1716): centered bordered Paragraph with install hint; r look again / q quit
- `centered()` helper :122-131 (no Layout::Flex used)
- Empty-quote helper truncates to 30 with "..." :1719-1721
- ui.rs uses these Layout constraints only: Length, Min, Percentage (no Fill/Ratio/Max). Layout calls: :188, :200, :213, :220, :1610, :1616
- NOT used anywhere in ui.rs (grep to confirm below): Table, List, Tabs, Scrollbar, Gauge, Sparkline

## Corrections/confirmations
- grep over src/ confirms ui.rs imports only Block, Clear, Paragraph, Wrap from ratatui::widgets (ui.rs:9); no Table/List/Tabs/Scrollbar/Gauge/Sparkline anywhere in src/. Only `Constraint::{Length,Min,Percentage}` used (grep shows Percentage only at ui.rs:1616; Length/Min at :188-221, :1610-1614). No Fill/Ratio/Max/Flex.
- crossterm is used via ratatui re-export: `use ratatui::crossterm::event::{self, DisableMouseCapture, EnableMouseCapture, Event}` main.rs:10; `ratatui::init()` main.rs:185, `ratatui::restore()` main.rs:208. (Cargo.toml has no direct crossterm dep, :16-22.)

## 3. Styling: theme.rs (528 lines, verified)
- Colour depth enum Rgb | Ansi | Mono (theme.rs:13-18). Detection `depth(mode, env)` :42-61: explicit --color wins; Auto: NO_COLOR non-empty or TERM=dumb -> Mono; COLORTERM truecolor|24bit, or WT_SESSION set, or TERM ends "-direct" -> Rgb; else Ansi. Env read in `ColorEnv::from_system` :30-38 (NO_COLOR, COLORTERM, TERM, WT_SESSION). No 256-colour (Color::Indexed) mode: only Rgb/16-colour/mono. Unit-tested :416-465.
- RGB palette (Tokyo-Night-like) :101-113: muted 7f88ad, border 4a5275, accent 7aa2f7, accent2 bb9af7, ok 9ece6a, warn e0af68, err f7768e, sel_bg 2c3a66, on_accent 16161e, chip_bg 2a2f45.
- Ansi palette :114-126: DarkGray muted/border, Blue accent, Magenta accent2, Green ok, Yellow warn, Red err, sel_bg Reset (selection uses REVERSED instead :244), on_accent Black.
- Mono :127-139: all Color::Reset; fg() returns Style::default (:147-153); muted/border use Modifier::DIM (:166-168, :184-186); chip = REVERSED|BOLD (:218); matched = BOLD|UNDERLINED (:259); key = BOLD (:234).
- "Body text keeps the terminal's own foreground" (theme.rs:4-5, text() = Style::default :156-158). No background colour ever painted for body.
- Modifiers used: BOLD, DIM (mono only), ITALIC (stale rows :180), REVERSED (selected in non-RGB, chip in mono), UNDERLINED (selected_unfocused non-RGB :252, matched in mono). Not used: blink, strikethrough, slow-blink.
- Styles: text, bold, muted, dimmed(=muted), stale(muted+italic), border, border_focus(accent+bold), accent, accent2, ok, warn, err(bold), chip(on_accent on accent bg, bold), key(accent on chip_bg bold in Rgb), selected (Rgb: bg sel_bg + bold; else REVERSED), selected_unfocused (Rgb: bg chip_bg; else UNDERLINED), matched (warn+bold), header (accent2+bold), source(id) per-source hue :268-286, recency(r) Day ok+bold / Week ok / Month text / Older muted :288-295
- Per-source hues table SOURCE_HUES: 12 entries (name, rgb hex, ansi Color) :68-81; unknown ids hashed (h*31+b, start 7) mod 12 :276-280
- Glyph sets Unicode vs ASCII (--ascii) :298-401: ellipsis …/..., checkbox ●/○ vs [x]/[ ], error ✗/!, none –/-, dup ◆◇ vs *~, cursor ▌ vs >, sort ▲▼ vs ^v, arrow →/->, dot ·/|, scrollbar thumb ┃/# track │/|, spinner braille 10 frames ⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏ vs |/-\ (:364, :391), border ROUNDED vs custom "+-|" ASCII_BORDER (:327-336, :392). Spinner frame = (mono_ms/80) % len (:398-400). Note: code uses ●/○ for checkboxes, spec says [x]/[ ] (SPEC-tui.md:93).
- Test asserts mono mode emits no fg/bg (theme.rs:467-485), ascii glyph set all ASCII (:495-527).

## 4. Text handling: text.rs (133 lines, verified)
- unicode-width: `UnicodeWidthStr::width` / `UnicodeWidthChar` (text.rs:3, 6-8; ui.rs:10). 
- tilde(path, home): only whole path component (:11-20).
- truncate_left (keep end, ellipsis in front) :23-43 and truncate_right :46-66: per-char width sum; ellipsis-only if room==0.
- first_line (stderr) :69-74; plural :77-79.
- ui.rs Cell::spans additionally: measures whole-string width (VS16 aware, ui.rs:66-71), never strands zero-width marks (:86-89), pads to exact cell width (:111-113).
- Test with CJK "日本語のパッケージ" ensures width <= max (text.rs:115-120).
- No word-wrap logic of its own; only Paragraph `Wrap{trim:false}` on the right-docked details (ui.rs:1428-1430).
- Line/Span composition: everything builds `Vec<Span>` -> `Line::from` -> `buf.set_line` (ui.rs throughout). Fuzzy-match highlight = `Cell::push_marked` with `positions: &[usize]` (char indices) `base.patch(mark)` (ui.rs:55-64).

## 7. Non-UI algorithms
### fuzzy.rs (187 lines, verified)
- Hand-written, no crate. NOT fzf-style scoring. Query lowercased once (`c.to_lowercase().next()`, :21-30), trimmed. `match_str` (:46-80): (1) contiguous-substring search via `windows(q.len()).position` -> Exact (start 0, same len) / Prefix (start 0) / Substring; positions = contiguous range (:55-67). (2) else greedy leftmost subsequence scan (:68-79) -> Subsequence with first-greedy positions. No gap/boundary/camelCase bonus. Rank enum ordered Exact<Prefix<Substring<Subsequence (:8-13).
- `match_row` (:98-119): best of name and each bin; lower Rank wins; name wins ties; stops at Exact.
- Complexity: O(n*m) per candidate, allocs a Vec<char> per candidate per keystroke.
- Tests: ranks table (:129-146), positions (cmn -> [0,7,9] :149-154), 2000-row filter must take <16 ms (:177-186).
### sort.rs (220 lines, verified)
- SortKey Name/Installed/Source/Version cycle (:6-39). name_cmp = case-insensitive then raw (:50-53). version_cmp (:57-91): splits into digit/non-digit runs, digit runs numeric by trimmed-zero length then lexicographic (arbitrary-size ints), digit > text, shorter < longer. nulls_last helper (:94-101): missing values last regardless of direction. compare(a,b,key,reverse) :105-118; Installed = newest first by default (`y.cmp(&x)`); name tie-break always ascending then source.

### timefmt.rs (301 lines, verified 1-200; rest = tests)
- No chrono/time crate: hand-written ISO-8601 parser `civil()` (:33-59) + Howard-Hinnant `days_from_civil` (:62-70) + UTC offset parse `offset_seconds` (:74-88, rejects stamps without offset) -> `parse_ts` unix secs (:91-96). Absolute display uses civil fields as written, no TZ database (:3-4).
- `absolute` "23 Sep 2026 10:44" (:103-113); `absolute_short` "23 Sep 10:44" (:116-125).
- `relative(now, ts)` (:128-146): <60s "now", <1h "Nm ago", <2d "Nh ago", <60d "Nd ago", <365d "Nmo ago" (age/30d), else "Ny ago" (age/365d).
- `recency` Day <1d, Week <7d, Month <30d, Older (:157-168) used only for colour.
- Window enum H1,H24,D7(default),D30,All (:172-198).
- No diff algorithm in TUI so far: diffing is done by `pkgs diff --json` (SPEC-tui.md:154); TUI only renders added/removed/changed (to be confirmed in app.rs/model.rs).

## 6 + 5. main.rs (243 lines, verified) event loop / threads / terminal
- Concurrency: std::sync::mpsc channel (main.rs:6,135); one `Msg` enum {Input(Event), Pkgs(PkgsMsg)} (:22-25). No async runtime. Dedicated input thread blocking on `event::read()` forwarding to channel (:195-201). One short-lived `std::thread::spawn` per pkgs child (Runner::one :55-87): ReadCache, StartLive{run}, RunDiff, WriteSnapshot; Locate runs inline (:56-62).
- Effects pattern: App (pure logic, lib.rs:3-4) queues `Effect`s; Runner drains via `app.take_effects()` (:43-52). 
- Event loop (:99-128): `app.tick(now_unix, elapsed_ms)` -> `terminal.draw(|f| ui.render(f, app))` -> `rx.recv_timeout(wait)` where wait = 80 ms if `app.animating()` (spinner) else 1 s (:110-115); drains with try_recv (:118-120); no fixed-rate tick; redraw happens after each message batch or timeout. Redraw is full-frame each loop (ratatui buffer diff does the minimising).
- Timer/ticks: 80 ms while animating, 1 s idle (for relative ages + toast expiry) (:110-114).
- Terminal setup: `ratatui::init()` (:185) (ratatui default: raw mode + alternate screen + panic hook), `ratatui::restore()` (:208). Mouse: `execute!(stdout(), EnableMouseCapture)` unless `--no-mouse` (:186-188); panic hook disables mouse (:189-193); disabled on exit (:205-207).
- Input events handled: Key -> app.on_key, Mouse -> app.on_mouse, everything else ignored `Msg::Input(_) => {}` (:90-96). NO bracketed paste (no EnableBracketedPaste in main.rs; Event::Paste ignored). Resize: Event::Resize falls into the ignored arm but still wakes recv and loop redraws; ratatui's draw autoresizes -> inferred; need check in tests.
- Pre-UI children: cache child spawned before terminal init (:172-180) matching SPEC-tui.md:56-59.
- stdout must be TTY else exit 1 (:131-134).
- State persistence loaded before start (:139-143), saved on exit if changed (:214-219); path from XDG_STATE_HOME/HOME (:139-142).
- Clipboard: Probe::from_system, `--clipboard` forcing, else select (:149-154).
- Exit codes: 0 ok, 1 usage/terminal error, 4 pkgs missing (:220-224).
- lib.rs (17 lines): modules app, cli, clipboard, fuzzy, model, pkgs, sort, state, text, theme, timefmt, ui. "the logic (`app`) never touches a terminal or a process" (lib.rs:3-4) => model/update/view separation.

## 6. pkgs.rs (429 lines, verified 1-366; rest tests) - data loading
- Subprocess only: `std::process::Command`; stdin null. Four invocations, all naming subcommand (pkgs.rs:1-2): `pkgs list --cached --json` (read_cache :179-193, blocking `.output()` via `run` :139-150), `pkgs list --jsonl` (stream_live :295-366, spawn with piped stdout/stderr), `pkgs diff --json [--run ID|--cached]` (:196-220), `pkgs snapshot --json [...]` (:223-238).
- Locate pkgs: `--pkgs-bin`, then PKGS_BIN, then `pkgs` on PATH; own `split_paths` + exec-bit check via `PermissionsExt` (:100-131).
- Exit codes: cache 0 ok / 3 NoCache / other Failed (:184-192); diff 0|2 with stdout parse, 3 -> NoSnapshot if stderr contains "snapshot" or empty (:201-218); snapshot 0|2 (:228-236).
- Stream: `BufReader(stdout).lines()` line by line; each line -> `step()` (:261-291) -> `PkgsMsg::{Start,Source,End,StreamSchema,StreamFailed}` forwarded via closure -> mpsc to UI thread. Stderr drained on a separate thread (:312-320). Child killed on schema mismatch (:339-344) or malformed line (:355-357). Missing `end` -> StreamFailed with error_line (:360-365).
- Parsing: serde_json per JSONL line via `parse_event` (model.rs) - confirm below.
- Observation enum Run(id)/Cached/Fresh -> args `--run ID` / `--cached` / none (:21-39).
- error_line prefers stderr line starting "pkgs:" (:154-168); `clip()` caps at 60 chars +"..." (:240-248).
- Streaming updates = per-source replacement events (SPEC-tui.md:49-52).

## 6. clipboard.rs (275 lines, verified 1-200; rest tests)
- Backends enum Clip | Wl | Xclip | Xsel | Osc52 (:12-18). Probe struct gathered once (:35-66): WSL = /proc/sys/fs/binfmt_misc/WSLInterop exists or WSL_INTEROP env (:57), clip.exe file at /mnt/c/Windows/System32/clip.exe (:8, :58), WAYLAND_DISPLAY, DISPLAY, wl-copy/xclip/xsel on PATH.
- select order (:69-81): clip.exe > wl-copy > xclip > xsel > OSC 52 fallback. `--clipboard clip|wl|x|osc52` forces (:84-96).
- copy(): strips one trailing "\n" (:168); external tools get UTF-8 via stdin pipe (`pipe_to` :108-129; xclip -selection clipboard, xsel --clipboard --input, wl-copy, clip.exe).
- OSC 52 hand-written: `\x1b]52;c;<base64>\x07` (:158-160) with hand-written base64 encoder (:131-155) written straight to stdout lock + flush (:174-178) - i.e. escape sequence emitted while ratatui owns the screen.
- `trait Clipboard {name, copy}` injectable for tests (:99-102).

## 6. state.rs (201 lines, verified 1-110; rest tests) and model.rs (507 lines, verified 1-260)
- state.toml at $XDG_STATE_HOME/pkgs-tui/state.toml else ~/.local/state/pkgs-tui/state.toml (state.rs:52-60). Fields: sidebar bool, details bool, recent_window str, [sort] all/recent/diff keys, [reverse] all/recent/diff bools (:63-100). Defaults: sidebar true, details true, window 7d, sort all=name recent=installed diff=source (:38-49). Parsed with `toml` crate (`text.parse::<toml::Table>()` :65); written by hand-formatted string `render` (:102-110). Corrupt -> defaults field by field.
- model.rs: serde `Deserialize` structs: Package (name, version, source, scope, path, bins[], installed_at, installed_at_basis, requested default true, origin, commands{remove,upgrade,info}, extra: serde_json Map, instance_id) :28-53; Source{id,label,available,enabled,count,duration_ms,error} :86-100; DupCopy/DupGroup/Duplicates :102-152; Envelope{schema,generated_at,host,pkgs_version,run_id,sources,packages,duplicates} :154-171; StreamEvent tagged enum `#[serde(tag="event")]` Start/Source/End/Unknown(`#[serde(other)]`) :173-200; Diff{baseline, added, removed, changed[{before,after}], unobserved, scope_changed} :217-233; SnapshotResult :236-249. `SCHEMA = 1` :11; ParseError Schema(n)/Malformed :251-258.
- Row identity `RowKey{source,id}`; id = instance_id, fallback = name\x1f path \x1f json(extra) (:62-83).
- Bash implication (observation, not code): JSON parsing of nested objects (`extra` Map<String,Value>, duplicates tree, tagged enums) is serde here; no jq/other in this repo.

## 5. Input: app.rs 1134-1550 (verified)
Modes = Focus {Filter, Sidebar, Table} (app.rs:46-52 region; dispatch :1167-1171) + Overlay {None, Help, ConfirmSnapshot} (:53) + `missing` screen. Key kind Release ignored (:1135-1137). Ctrl-C quits everywhere (:1139-1142).
- Missing-pkgs screen (:1143-1150): q/Esc quit, r relocate.
- Help overlay: ANY key closes (:1152-1155). Mouse Down closes it (:1356-1358).
- Confirm snapshot overlay: any key closes; only y/Y writes snapshot (:1156-1164).
- Filter mode (key_filter :1180-1217): Esc = clear filter + focus table (:1182-1185); Enter/Tab = keep, focus table (:1186); Backspace pops last char (:1187-1191); Ctrl-U clear (:1192); Ctrl-W delete word, separators whitespace/-/_ (:1193-1203); Down/Up, Ctrl-N/Ctrl-P move selection while typing (:1204-1207); PgDn/PgUp (:1208-1209); any Char w/o Ctrl/Alt appends (:1210-1214). No in-line cursor movement (append-only at end, cursor drawn at end ui.rs:370-373). Filters on every keystroke (`set_filter` -> `rebuild` :1174-1178).
- Sidebar mode (:1219-1242): Tab/Right/Esc/l back to table; Down/j, Up/k; Home/g, End/G; Space toggle; Enter solo source (press again on lone source = show all :1444-1457); else falls to key_common. Ctrl chords ignored.
- Table mode (:1244-1291): Ctrl-d/u half page, Ctrl-n/p line (:1247-1255); Down/j, Up/k, Home/g, End/G, PgDn/PgUp; Enter toggles details pane (:1264); Tab/Left/h focus sidebar (toast "no room for the sources list at this size" if compact :1266-1269); Esc -> view All, else clears filter (:1275-1281); x u i y Y copy (:1282-1286).
- Common (:1294-1348): q quit; ? help; / filter focus; r refresh (toast "already refreshing" if running :1486-1489); s cycle sort; o reverse sort; S toggle sidebar; n recent; N cycle window (and switch to Recent); d diff; D dups; ] [ next/prev view (wraps :1430-1434); w snapshot confirm (guards: busy, no data :1324-1332); a all sources; 0-9 toggle nth source (0 = 10th :1339-1345).
- Mouse (on_mouse :1350-1391): wheel over sidebar moves sidebar selection (:1363-1369); wheel elsewhere moves table by 3 (:1370-1371); left click on header tab switches view (:1373-1374), on table row selects + focuses table (:1375-1380), on sidebar row selects + toggles (:1381-1386). Hit regions rebuilt every frame (ui.rs:173, :326, :388, :570). Ignored while overlay open (except click-to-close help). No drag, no right-click, no double-click.
- Bracketed paste: not enabled (grep main.rs: no EnableBracketedPaste; Event::Paste dropped by handle() main.rs:94). Resize: no Resize arm in on_key/on_mouse; handled implicitly by redraw + `compact` recalculation per frame (ui.rs:182-187).
- Copy logic (:1503-1549): text per CopyWhat Remove/Upgrade/Info/Path/Name; missing -> toast "no <thing> for <name> (<source>)" (:1519); dups copy w/o owner -> "not in inventory: <path>" (:1516); refuses text containing U+FFFD (:1539-1542); success toast `copied: <text>` (:1544); failure `copy failed: <e>` (:1545).
- Selection scrolling: move_by clamps (no wrap) (:1395-1402); select(usize::MAX) clamps to last (:1404-1407). View switch remembers per-view selection key (:1414-1426).

## 6/7. app.rs state machine & filtering (1550 lines; verified 1-130, 396-800, 830-1070, 1134-1550)
- lib.rs:3-4 / app.rs:1-3: App is pure (no terminal/process); input as KeyEvent/MouseEvent/PkgsMsg, outward work as `Effect` (Locate, ReadCache, StartLive{run}, RunDiff{request,observation}, WriteSnapshot{observation} - app.rs:165 region + main.rs:55-87).
- Enums: View {All,Recent,Diff,Dups} (:21-26); Focus {Table,Filter,Sidebar} (:46-50); Overlay {None,Help,ConfirmSnapshot} (:53-57); SrcState {Stale,Pending,Done,Error(String),Unavailable,Disabled} (:61-70); ChangeKind Added/Removed/Changed (:104-108); Live {Idle,Running,Done,Failed} (:142 region); Toast kinds Ok/Error/Info.
- Toast: `TOAST_MS = 3000` (:298); expires in tick() against monotonic ms (:402-404). 
- tick(): `minute_changed` -> rebuild Recent view so window slides (:399, :405-407). animating() = live running || snapshot_busy || diff Loading || toast present (:411-416) -> 80 ms poll else 1 s.
- Message routing with run numbers / request numbers to drop superseded results (:428-461).
- on_cache (:480-527): merges cache rows marked stale=true, skips sources the live run already reported, sets duplicates only if live `end` not yet seen (:506-508), badge `data_from_cache`.
- on_start (:529-567): reorders source list by pkgs order; Pending/Unavailable/Disabled; old sources not in run kept unconfirmed until `end`.
- on_source (:569-595): replaces rows for that source (`rows.retain` + extend) unless source.error set (keeps old rows unconfirmed); rebuild keeping selection by identity.
- on_end (:597-637): exit not 0/2 -> failure; drops sources not in run; stale pending; sets duplicates; invalidates diff.
- dup marks: owner RowKey -> hidden bool (OR across copies) (:652-663).
- compute() (:878-988) = the whole filter+sort pipeline, run on EVERY keystroke/data event: iterate all rows -> source checkbox filter -> counts (all, recent) -> view predicate -> `match_row` on name+bins -> sort_by(rank then active sort comparator, :976-985). Diff rows & dup groups built similarly (:912-957). O(n log n) per keystroke; full re-sort each time.
- Selection identity kept across rebuild by RowKey (SelKey::Pkg / SelKey::Copy(path)) (:990-1068); until user has moved (`touched`) selection stays at top as data streams in (:1050-1052).
- Diff = NO algorithm in TUI: `diff_data` just flattens pkgs's `added/removed/changed[before,after]` into DiffRows (:749-775). Observation naming (Run/Cached/Fresh) :679-687.
- CLI (cli.rs 254 lines, verified 1-140): lexopt; flags --pkgs-bin --clipboard --no-cache --source (repeatable, comma list) --view --since --ascii --color auto|rgb|ansi|none --no-mouse --version --help, positional QUERY (cli.rs:10-15, :17-40). Extra beyond spec: --color, --no-mouse, --help.

## 9. Testing (verified)
- tests dir: app.rs 1124 lines/49 #[test], cli.rs 152/5, process.rs 384/16, render.rs 187/17, review.rs 467/18, perf.rs 76/1; common/mod.rs 260 lines. Unit tests in src: cli 4, clipboard 4, fuzzy 5, model 9, pkgs 5, sort 6, state 5, text 5, theme 4, timefmt 5 (grep -c '#[test]').
- Harness (tests/common/mod.rs:67-170): constructs `App` with injected `Recorder` clipboard (:41-48), pretends NOW = 2026-09-23T18:30:00+02:00 (:19), replays JSONL fixtures through `pkgs::step` (stream() :170-200 approx), drives `app.on_key` (keys(), key(), ctrl()).
- Golden snapshot: `render()` (common/mod.rs ~:215-235) draws with `Theme::new(Depth::Mono)` into `ratatui::backend::TestBackend::new(w,h)`, reads each `buffer[(x,y)].symbol()`, trims trailing spaces -> plain text. COLOUR/STYLE IS NOT SNAPSHOTTED (Mono theme; text only). `golden(name, actual)` compares with tests/golden/<name>.txt; `UPDATE_GOLDEN=1 cargo test --test render` regenerates (render.rs:1-3, common/mod.rs golden()).
- render.rs 17 tests -> 17 golden files in tests/golden (adapter_error, all, all_cached, all_end, all_filter_rg, all_spec_markers, ascii_all, ascii_dups, compact, diff, dups, dups_unowned, empty, help, recent, snapshot_prompt, wide). Sizes 120x30 mostly; help 120x34; wide 170x30; compact 70x20. Golden files are 30 lines (34 help) of up to 120 chars, 1.6-6 KB each; 504 lines total.
- Extra render assertions: no line wider than terminal (render.rs:17-22); compact hides "Sources"/"Details" (:125-129); status bar at 70x20 shows only toast "copied: ..." (:131-135); --ascii output is pure ASCII (`screen.is_ascii()` :149); every size 1x1, 19x4, 20x5, 40x10, 79x23, 80x24, 149x40, 150x40, 300x90 in 4 views draws without panic and within width (:163-187).
- Golden look (tests/golden/all_filter_rg.txt, wide.txt, help.txt read): header row `pkgs  All 499  Recent 7d 33  Diff  Dups   ● live 18:21`; filter row ` / rg                 54 of 499 packages`; left bordered panel "Sources" (24 cols, rounded corners, `1 ● apt  351`); middle bordered panel "Packages" with `sort name ▲` top-right, header row NAME ▲ VERSION SOURCE INSTALLED PATH, rows with `▌` cursor, scrollbar `┃` in last column, `…` left-truncated path; Details panel under (or right at >=150: wide.txt) ; footer `1 of 54 · sort name · all` + keycap hints; help is centred 84-col "Keys" box over the frame with Clear (help.txt). So the real layout = three separate bordered panels, not the single-border mock in SPEC-tui.md:90-116.
- Process tests (process.rs, 384 lines, 16 tests) run real `pkgs::` functions against fake `tui-fixtures/bin/pkgs` via per-test wrapper scripts + env vars (process.rs:1-30 read). Fixtures in {pkgs-root}/tui-fixtures: diff-full.json, envelope-empty.json, envelope-full.json (281,256 B), jsonl-adapter-error.txt, jsonl-full.txt (242,051 B), jsonl-malformed.txt, start-schema-2.txt, bin/pkgs; crate-own tests/fixtures/envelope-spec.json, jsonl-spec.txt. Fixture is ~499 packages.
- Test style: key-driving (`h.keys("/rg")`, `h.key(KeyCode::End)`), assertions on rendered text, selected_name(), toast text, clipboard recorder contents.

## 8. Performance (verified)
- SPEC-tui.md:238-245 NFR table: first frame <=100 ms (not met: cache read alone 165-184 ms per README V12; spec :240); filter keystroke -> redraw <=16 ms at 2000 rows (:241); <=50 MB RSS at 2000 rows (:242); 16-colour OK (:244).
- tests/perf.rs (76 lines, 1 test): builds 2000 packages (4 sources, 2 bins each; perf.rs:21-45), renders 200x60 on TestBackend, types "/" then "pk1t" char by char, measures each `on_key + terminal.draw` wall time, takes the worst: bound 16 ms in release, 120 ms in debug (`cfg!(debug_assertions)`, :69-73). Fuzzy unit test: 2000 names filtered <16 ms (fuzzy.rs:177-186). No RSS test in tests (grep below).

## Measurements stated in docs (verified: NOTES.md:48-58, FINDINGS.md:310-316, README.md:125)
- `pkgs list --cached --json`: 184, 172, 165 ms (NOTES.md:56). First frame with rows via tmux: 255, 201, 244 ms; bare tmux echo 26 ms (NOTES.md:56-57).
- RSS 9,240-9,296 kB with 527 real rows (NOTES.md:57; FINDINGS.md:314-316); 2,000 rows memory NOT measured; no RSS test in tests/ (grep of tests/src for rss/memory returned no test).
- Keystroke -> redraw, 2,000 rows, release: 4.836 / 2.772 / 5.794 ms; debug 38.7 ms (FINDINGS.md:311-314; NOTES.md:58). Measured on TestBackend 200x60 (perf.rs:56) - excludes terminal write cost.
- Real `pkgs list --jsonl` run: 2.27 s (NOTES.md:10, FINDINGS F-22). Cache 527-529 packages, 12 sources (NOTES.md:7, :9).
- Fixture sizes: envelope-full.json 281,256 B; jsonl-full.txt 242,051 B (wc -c).
- Test totals (NOTES.md:110): 157 passed, 1 ignored (unit 52, app 49, cli 5, perf 1, process 15, render 17, review 18).

## README deviations from SPEC (README.md:109-125, verified) relevant to a port
V1 diff view has no VERSION col; V4 selection follows identity only after user moves; V6 sidebar count = rows on screen; V8 extra keys o [ ] 0 h l Ctrl-d Ctrl-u, mouse; V9 --color/--no-mouse/--help; V10 view tabs in header, filter line shows N of M, freshness badge "refreshing 7/12 · cached 2h ago" then "● live HH:MM", details dock right >=150 cols, Recent shows absolute time; V13 lone-surrogate repair -> U+FFFD + refuse copy; V14 Ctrl chords never act as plain key; V15 dups block one line per copy.
- tests/cli.rs runs the real binary under `/usr/bin/script` pty after `stty cols 120 rows 30` (NOTES.md:78-79; cli.rs:66-110).
- NOTES.md:28-29 (D3): table hand-drawn, not Table widget, for per-char highlight, left-truncated paths, full-width selection bar, mouse hit-test.
- NOTES.md:26-27 (D2): no async runtime; one mpsc + input thread + one short-lived thread per child.
- NOTES.md:73-75 (D14): no time crate; hand-parsed timestamps.
- Known gap F-22: no timeout on hung pkgs child (FINDINGS.md:270-285).

## Not found in code (grep evidence: grep -rniE "resize|Paste|BracketedPaste|FocusGained|set_title" src/main.rs src/app.rs -> only two comment hits)
- No bracketed paste, no focus events, no terminal title, no explicit Resize handling, no horizontal scroll, no text wrap except Details right dock, no animation beyond braille spinner, no Gauge/Sparkline/Tabs widget, no popup other than Help/Confirm, no text input cursor movement (append/backspace only).

## Line counts (wc -l, verified)
src: ui.rs 1731, app.rs 1550, theme.rs 528, model.rs 507, pkgs.rs 429, timefmt.rs 301, clipboard.rs 275, cli.rs 254, sort.rs 220, state.rs 201, fuzzy.rs 187, main.rs 243, text.rs 133, lib.rs 17 = 6576 total (incl. inline unit tests: roughly ui+app+main = 3524 non-test lines).
tests: app.rs 1124, review.rs 467, process.rs 384, render.rs 187, cli.rs 152, perf.rs 76, common/mod.rs 260 = 2650 total; golden/ 17 files, 504 lines.
docs: SPEC-tui.md 304, README 159, NOTES 117, FINDINGS 373, PLAN 24.
