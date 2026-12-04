# bash-tui spike notes (append-only)

## 04 December 2026 — scope and decisions so far

- Goal: pure-bash library with Ratatui-level features. Showcase app, zero deps except `stty`.
- Terminal baseline: truecolor + synchronised update (`?2026`).
- Accepted: D1 bash ≥5.0, D2 integer greedy layout solver, D3 embedded width table, D4 no `$(`/pipes in hot path, D5 single sourced file with `tui::` prefix.
- Open: D7 (fall back to 256 colours), D8 (frame budget), D9 (original demo app), D10 (when to build the width table).

## 04 December 2026 — measurements (bash 5.2.21, WSL2)

Scripts in `bench/`.

- bench.sh (UTF-8 locale): diffing 10k cells one by one = 35 ms; comparing 50 rows ×100 = 35 ms (0.35 ms per screen); 200 `$(:)` = 103 ms; 10k function calls = 28 ms.
- Pty tests: without `stty -echo -icanon`, keys typed between `read`s echo onto the screen (`x y z` appeared). With it, nothing appears. `shopt -s checkwinsize; (:;:)` updates COLUMNS/LINES with no external command (COLUMNS went from 1 to 123).
- sub3.sh, ns/op (with the empty-loop baseline subtracted), UTF-8 vs C locale:

  | op | UTF-8 | C |
  |---|---|---|
  | ascii200 `${a:150:1}` | 2231 | 896 |
  | cjk200 `${s:150:1}` | 9280 | 1481 |
  | ascii200 row `==` | 4203 | 1889 |
  | cjk200 row `==` | 22017 | 4842 |
  | cjk prefix100 `==` | 30588 | 3567 |
  | 800B prefix400 `==` | 21028 | 6143 |
  | 800B strip fillers `//` | 8094 | 2785 |

- Conclusion: multibyte-aware string ops in a UTF-8 locale are 2–8× slower. Keep the buffer byte-addressed: run the core under `LC_ALL=C` with fixed-width cells.
- sub2.sh: bash 5.2 `patsub_replacement` (`&` in `${t//pat/&...}`) pads text to 4-byte cells at C speed. A 3-pass UTF-8 pad round-trips `日本 ─│ ⣿é` (32 bytes = 8 cells, stripped back to the same text). `&` needs bash 5.2, which raises D1 from 5.0 to 5.2.

## 04 December 2026 — core buffer format chosen for the spike

- Glyph row: 4 bytes per cell = UTF-8 codepoint padded with `\x01` fillers. A cell of 4 fillers is the continuation placeholder after a wide character and prints as nothing.
- Style row: 2 ASCII bytes per cell = interned style id. A table maps id → absolute SGR parameters (`0;…`).
- Byte offset = column × 4 (glyph) and column × 2 (style). All slicing is O(1) arithmetic in C locale.
- Diff: per row, binary search for the first and last differing cell; emit the span in runs of one style; strip fillers with one `//` per run.
- Character width comes from byte-pattern passes: CJK/Hangul/fullwidth 3-byte leads and F0 9F/F0 A0+ 4-byte leads count as wide. Zero-width marks are dropped. This approximates D3 (width table).

## 04 December 2026 — core v1 results (`core_v1.sh`, `scenarios.sh`, `verify.py`)

- Correctness: in all 4 scenarios at 200×50, the final screen replayed through pyte matched the back buffer: glyph, fg, bg and bold, 0 mismatches over 10k cells each. Wide characters land as char + "" in pyte. Negative test: corrupting one expected cell gave mismatches=1, exit 1.
- Timings (results/run1/timings.tsv), µs per frame averaged over 30 frames:

  | scn | draw | flush | bytes/frame | first full flush |
  |---|---|---|---|---|
  | idle | 16112 | 1833 | 0 | 24441 |
  | dash (4 rows change) | 15814 | 3379 | 638 | 25263 |
  | half gradient | 34670 | 145418 | 179405 | 144198 |
  | full gradient | 33992 | 301191 | 358772 | 295390 |

- fff study (agents/fff-study.md): EXIT trap covers SIGINT (tested). Escape parsing must read to the final byte 0x40–0x7E (fff's 2-byte read leaks `;5C`). Under LC_ALL=C, `read -n1` returns bytes, so the key reader must reassemble UTF-8. A WINCH signal does not interrupt `read`, so `read -t` polling is needed. TSTP/CONT handling is missing in fff and needed here.
- Scaling (results/scale.log): pattern substitution is linear (pad 640 chars 65 µs, strip fillers from 2560B 187 µs). `out+=` goes from 1 to 3 µs per append at 16k appends: mildly superlinear, not the culprit.
- Profile (results/put-profile.log): `tui::put` costs 78 µs = `tui::cells` 11 + `tui::put_cells` 46 + call overhead. An 800B row copy costs 2.5 µs and `==` on 800B costs 6 µs. On 10.4 KB, `==` costs 65 µs and a 2 KB substring 13 µs. **Every expansion copies the whole variable, so `${row:off:len}` costs O(len(row)), not O(len).** Walking a long row cell by cell is therefore O(W²). That is where the 30 µs per unique-style cell in flush comes from.
- patsub `${c//????/SGR&}` on 10 cells: 3.5 µs. Splitting fixed-width strings with patsub then IFS gives O(1) array access per cell.

## 04 December 2026 — core v2 design

- Row draw lists with memoised replay: `tui::put` only appends the operation to the row's key string plus a flat op array. At flush, a row whose key equals last frame's key is skipped outright. Only rows whose key changed are replayed into the cell buffer and diffed. This keeps the immediate-mode API while doing retained-mode work.
- Emission: split the diff span into arrays (patsub + IFS, `local -; set -f`), then do about 3 operations per cell over short strings. Strip fillers once per row.

## 04 December 2026 — core v2/v3 results

- v2 (draw lists + array emission), results/run2: idle draw 2466 / flush 475 µs; dash 2715 / 5056 µs. Draw cost fell 6× against v1. Output stays byte-identical in length (idle 15492B, dash 35133B in both v1 and v2).
- Flush profile, one 200-cell row with a unique style per cell (results/flush-profile.log): emitting one cell at a time costs 1388 µs per row (~7 µs/cell) and is the floor. Building a pre-encoded row costs 451 µs (2.25 µs/cell, one append each). The binary-search line in that log is invalid (a bench bug: `mid` was not an integer variable).
- v3 adds `tui::put_encoded X Y N ENC` for canvas-like widgets that rebuild every frame. Its cells become reserved cells (style id `\x7f\x7f`), and flush writes ENC whole whenever the row's key changes. Later ops overlapping it are re-emitted on top. The payload lives in a separate array (TUI_ENC) to avoid copying it on every parse.
- Output is accumulated in an array and joined by one `printf '%s' "${out[@]}"`.
- Verification: `verify.py --same` replays two streams through pyte and compares the final screens cell by cell. half vs ehalf and grad vs egrad: 0 mismatches. The popup over the gradient is included in both.
- results/run5.log, median of 3 runs, 200×50, µs per frame:

  | scn | draw | flush | total | fps |
  |---|---|---|---|---|
  | idle | 2734 | 447 | 3181 | 314 |
  | dash | 2682 | 5665 | 8347 | 119 |
  | half (slow path) | 19418 | 75993 | 95411 | 10 |
  | grad (slow path) | 32185 | 131064 | 163249 | 6 |
  | ehalf (encoded) | 21197 | 25303 | 46500 | 21 |
  | egrad (encoded) | 36076 | 14685 | 50761 | 19 |

  First full repaint at 200×50 takes about 70–120 ms (once, and after each resize).
- Against D8 (frame budget): text UI at 60 fps is met with about 2× headroom at 200×50. A full-screen per-cell canvas runs at ~19 fps (target 15–20), limited by draw at ~3.6 µs per cell of bash work.
- demo.sh, driven in a pty via `script` with keys fed (results/demo-pty*.out, replayed by screen.py): exits 0 and restores the terminal. 120×30 with a 9-row gradient and the popup: 60 fps (capped). 200×50 with a 13-row gradient: 47 fps, draw 12.1 ms, flush 5.1 ms.
- D4 lint: the only `$(` in core.sh is `stty -g` in tui::init. The other grep hit is a `|` inside a comment.

## 04 December 2026 — open items found by the spike

- D1 needs to be bash ≥5.2, not 5.0: `patsub_replacement` (`&`) is load-bearing for text→cells.
- New D11 (locale scope): `LC_ALL=C` is currently exported globally while the library is loaded, so the app's own `${#s}` counts bytes. Options: global plus documented, or switch per call (measured ~9 µs per switch).
- Encoded ops are not clipped (x<0 or x+N>W is the caller's problem). Combining marks are dropped. Wide detection is approximate byte ranges, pending D3 (width table).
- Not built: TSTP/CONT handling, UTF-8 key reassembly under LC_ALL=C, mouse, bracketed paste.

## 04 December 2026 — pkgs-tui inventory (agents/pkgs-tui-inventory.md)

- The target is `{pkgs-root}/tui-rust`: 6,576 lines of src, ratatui 0.30.
- It imports only Block, Clear, Paragraph and Wrap. Table and scrollbar are drawn cell by cell. Layout uses Length/Min/Percentage only.
- 17 golden renders are Mono plain text, so `tui::dump` can diff against them directly.
- Hard parts for bash: JSON/JSONL parsing (envelope fixture 281 KB), per-keystroke fuzzy filter + sort (budget 16 ms at 2000 rows), subprocess streaming alongside input, VS16-aware width.
- Idea, not measured: sort once per sort key, then filter as a stable subset into 4 rank buckets. That removes per-keystroke sorting.
- Handoff for the recreation work: spike/HANDOFF.md (not durable).

## 04 December 2026 — JSONL load probe (bench/json-probe.sh, results/json-probe.log)

- The probe reads pkgs' jsonl-full.txt (242 KB, 14 lines): split each source line into package records with one patsub, then one `[[ =~ ]]` per field (name, version, source, installed_at). Result: 499 records (matching `grep -o '"name": "'` = 499) in 59–69 ms over 3 runs.
- This is not a full JSON parser: it ignores escaped quotes, nested `extra`/`commands`, and surrogates. Expect a full parser to cost more.

## 04 December 2026 — pkgs-tui spike: library components (core.sh)

- core.sh snapshot before this work: core_v3.sh.
- Added to core.sh, each driven by what pkgs-tui's ui.rs needs:
  - `tui::sty FG BG ATTR` structured styles (truecolor 'r;g;b', bare SGR colour codes, attribute bits) and `tui::patch BASE OVER` (Ratatui Style::patch, cached per pair). Needed for the selection bar patched over coloured spans.
  - Line builder: `tui::ln`, `ln_add TEXT SID`, `ln_pad`, `ln_fit W PAD [FROM]` (cut with ellipsis / pad; FROM lets one line hold several fitted cells), `ln_add_left TEXT W` (text.rs truncate_left), `ln_patch SID`, `ln_put X Y [MAXW]`. A line is cells + style ids, so a table row is one put_cells op.
  - `tui::split N L<n>|P<n>|M<n>...`: greedy integer layout (D2, integer greedy layout solver). Leftover goes to Min items, else the last item; overflow shrinks Min first, then fixed items from the last.
  - `tui::block X Y W H SID` (rounded or ASCII via TUI_BOX), `tui::block_title` (left/right, top/bottom), `tui::fill` (Clear), `tui::vscroll` (ui.rs scrollbar formula).
  - `tui::key T`: CSI/SS3 read to the final byte, UTF-8 reassembly under LC_ALL=C, C-a..C-z, M-x, named keys. `read -d ''` so Enter arrives as a byte.
  - Terminal cursor: `TUI_CURSOR="X Y"` is re-placed after each frame, hidden when empty.
  - `tui::base64` / `tui::osc52`: pure-bash clipboard. base64 matches coreutils on 7 cases including UTF-8.
- test_widgets.sh: 17/17 headless checks (split, fit, wide-char cuts, truncate_left, block/titles/scrollbar via dump).
- App files: pkgs/ui.sh (render), pkgs/app.sh (state, keys), pkgs/pkgs-tui.sh (main), pkgs/golden.sh (headless golden diff), pkgs/bench_ui.sh (keystroke to frame). The model layer pkgs/model.sh is delegated (agents/pkgs-model.md).

## 04 December 2026 — pkgs model layer

- Delivered spike/pkgs/model.sh (`pk::` namespace), test_model.sh (171 checks, run plain and under `set -u`, all pass), bench_model.sh, oracle_model.py (Python oracle, verification only). Full write-up: spike/agents/pkgs-model.md.
- Deviation: `PK_EXTRA` is sorted by key. serde_json here has no `preserve_order`, so Rust's `Map` is a BTreeMap and ui.rs shows extras sorted (golden recent.txt:26).
- Bash facts measured (5.2.21, LC_ALL=C, this box): `[[ =~ ]]` 23 us per call (regcomp every time); substring of a 166 KB string 260 us (O(length)); simple command dispatch about 1 us; array element read 1 us sequential, 3 us random; printf with a backslash-u escape under LC_ALL=C prints the escape text, so UTF-8 must be encoded by hand.
- JSON reader: split the line once in C on `"` (`local IFS='"'; P=($1)`); even slots are structure, odd slots are string content. No regex, no `$( )`. 499 rows load in 0.63 s (1.3 ms per row); that is the per-field function-call floor.
- Filter: one `case` per rank decision beat `[[ ]]` chains by 40%; a name-only fast path (one test over all bins joined) beat it by another 35%. 2000 rows, perf.rs query: 10 to 22 ms per keystroke against a 16 ms budget. Whole-set patsub with extglob is quadratic (23 s on 78 KB): do not use.
- The test suite caught two defects the fixture diff did not: unescaped `\u` sequences (the printf finding above) and stale version sort keys after a reload.

## 04 December 2026 — pkgs-tui spike: results

- **Parity:** pkgs/golden.sh passes 6/6 against tui-rust goldens (all, all_filter_rg, all_end, recent, compact, help). Results in results/golden-run7.log; renders and diffs in results/golden/.
  - Bugs fixed on the way:
    - the sort-arrow REPLY was clobbered by `ln_add`;
    - sidebar fixed width was 1 too wide (ui.rs:431 sums to 6+glyphs);
    - the model's synthetic fallback `PK_ID` (has \x1f) showed as "id …";
    - column globals were assigned as strings (`C_VER=version`).
- **Interactive** pkgs/pkgs-tui.sh, in a pty via `script` with screen.py replay:
  - With the fixture (results/pkgs-pty1.screen): `/rg`, enter, j j ↓, `s` all work. Selection identity survives a re-sort ("14 of 54"). Exit 0, terminal restored.
  - With the real `pkgs list --jsonl` (results/pkgs-pty2.screen): 528 packages. pkgs' own stderr line ("Installed 2 packages…") leaks above the alt screen.
  - The user's first run died on `set -u` in model.sh; the model agent fixed it.
- **Speed** (bench_ui.sh → results/bench-ui3.log; keystroke→frame includes flush to /dev/null; Rust's perf.rs excludes terminal writes). After the optimisations below:

  | case | navigation (j) | filter keystroke | first frame |
  |---|---|---|---|
  | fixture 499, 120×30 | 7–30 ms | 44–49 ms | 750 ms |
  | fixture 499, 200×60 | — | 21–144 ms | 843 ms |
  | synth 2000, 200×60 | 26–28 ms | 117–154 ms | 2.5 s |

  - Budget (SPEC-tui.md:241): ≤16 ms per keystroke at 2000 rows. **Missed:** navigation by ~1.7×, filter by ~8–10×.
  - First frame target ≤100 ms is missed too. Load is pk::load_jsonl at 0.63–0.69 s for 499 rows; Rust takes 201–255 ms.
- **Profile of one filter keystroke** (2000 rows, 200×60, results/profile-filter.log; the wrappers inflate the numbers):
  - rebuild ~30 ms: pk::filter 17, colmax 11–18;
  - table render ~47 ms: ~44 rows;
  - flush ~55–90 ms: _render_row ~31–37 ms replaying 6–7 ops per screen row.
- **Unit costs** (bash 5.2, this box):
  - empty function call ~2.5 µs; `tui::cells` on 11 ASCII chars 12 µs; `ln_add` ~33 µs; `ln_cell` (fused fast path) ~30 µs incl. call;
  - ui::row: 362 µs per row before the tail cache, 110 after;
  - filtered row: 382 µs (positions 63 + marked 63).
- **Optimisations applied, with measured effect:**
  - per-line memo (rows, sidebar lines, details): navigation render 30 → 11 ms at 499 rows, 85 → 18 ms at 2000;
  - column maxima once per filter result, in associative width tables (indexed arrays are linked lists, so random access in display order walks): columns 5–27 ms → 0.04 ms per frame;
  - `tui::ln_cell` / `tui::ln_cell_left`: ASCII fast-path fitted cells;
  - row tail cache (version..path per package and layout): unfiltered row 362 → 110 µs;
  - T-op text→cells cache in `_render_row`;
  - `_splice` fast path.
  - Run-based `_emit`: dash 5.6 → 4.0 ms flush, but per-cell-unique-style slow paths got worse (half 76 → 101 ms, grad 131 → 190 ms). The encoded paths (ehalf/egrad) are what canvases use and are unchanged. pyte verification is still 0 mismatches (results/run7.log).
- **Levers left** (not measured):
  - compose a screen row's ops by concatenation when they are sorted and disjoint (the common case) instead of N splices;
  - have pk::filter emit the column maxima in its own loop;
  - a faster loader (0.65 s);
  - a narrower diff region for flush.
  - Below ~1 µs per statement there is nothing left: bash's floor is the interpreter, so 16 ms at 2000 rows on a filter keystroke looks out of reach without cutting per-row work by ~10×.
- **Not ported:** diff/dups views, refresh/live streaming (the "● live" badge is static), snapshot prompt, mouse, wide golden (needs the spec fixtures with duplicates), state.toml persistence, Ansi16 checked only by code, not by eye.
