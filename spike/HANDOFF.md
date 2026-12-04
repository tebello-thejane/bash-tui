# Handoff: bash-tui → recreate the pkgs Ratatui TUI in pure bash

Written 04 December 2026. The next session's focus is to recreate the pkgs Ratatui TUI on top of the bash-tui core spike.

## Where things stand

- **Project:** ``. Not a git repo. The workspace is `spike/`.
- **Read first:** `spike/notes.md`, the append-only log of every measurement and decision. Add dated entries to it and never rewrite old ones.
- **Memory** (loads automatically): `bash-tui-decisions` (scope and D-codes) and `workspace-conventions` (subagents, notes.md, work under spike/).
- **Core library:** `spike/core.sh`, about 290 lines, sourced, `tui::` prefix. The v1 snapshot is `core_v1.sh`.
  - Buffer: 4-byte cells under `LC_ALL=C` with `\x01` fillers, plus 2-byte interned style ids.
  - Each row keeps a draw list and is skipped if its ops are unchanged from last frame. Changed rows are diffed and emitted with one `printf` per frame inside `?2026` (synchronised update).
  - API: `tui::style`, `tui::rgb`, `tui::cells`, `tui::put`, `tui::put_cells`, `tui::put_encoded`, `tui::clear`, `tui::flush`, `tui::init`, `tui::restore`, `tui::poll_resize`, `tui::dump`.
- **Harness:**
  - `scenarios.sh`: headless scenarios.
  - `run_all.sh`: 3 reps, median, verify.
  - `verify.py`: pyte replay, compared cell by cell with the buffer, or `--same` for two streams.
  - `screen.py`: prints the final screen from a pty capture.
  - `demo.sh`: interactive.
  - `bench/*.sh`: microbenchmarks.
  - Results are in `results/`.
- **Performance, 200×50** (results/run5.log): text UI 3–8 ms per frame. Full-screen per-cell truecolor canvas ~19 fps via `put_encoded`. First full repaint ~100 ms.

## Decisions (D-codes are stable; cite them with a gloss)

- **Settled:**
  - Q1 (purpose): a zero-dependency showcase.
  - Q2 (terminal baseline): truecolor plus synchronised update.
  - D6 (what zero-dep means): bash plus `stty` only.
- **Accepted by the user:** D1 (bash version), D2 (integer greedy layout solver), D3 (embedded width table), D4 (no `$(`/pipes in hot path), D5 (single sourced `tui::` file).
- **Not yet confirmed:** D1 amended to ≥5.2. `patsub_replacement` is load-bearing in `tui::cells`.
- **Open:**
  - D7 (fall back to 256 colours)
  - D8 (frame budget)
  - D9 (original demo app; recreating pkgs-tui overlaps it)
  - D10 (when to build the width table)
  - D11 (locale scope: global `LC_ALL=C` vs per-call switch at ~9 µs)

## Known gaps in the core (needed for pkgs-tui)

- No layout solver (D2), no widgets yet (Block with rounded borders and titles, Table, Tabs, Scrollbar, Paragraph), no Line/Span composition helper.
- Input: the key reader in demo.sh is minimal. Still needed:
  - read escape sequences up to the final byte 0x40–0x7E;
  - reassemble UTF-8 under `LC_ALL=C`;
  - TSTP/CONT handling.
  - A WINCH signal does not interrupt `read`, so keep polling with `read -t`.
  - See `spike/agents/fff-study.md`.
- Width: byte-range approximation only. Combining marks are dropped. pkgs-tui uses the `unicode-width` crate and truncates with `…`.
- `put_encoded` does no edge clipping.

## The target: pkgs TUI

- **Source:** `{pkgs-root}/tui-rust/`, ~6,600 lines of Rust across 14 files in `src/`; app.rs and ui.rs are the largest.
- **Crates:** ratatui 0.30, serde/serde_json, lexopt, toml, unicode-width.
- **Spec:** `{pkgs-root}/SPEC-tui.md`. Backend CLI spec: `{pkgs-root}/SPEC-pkgs.md`. The data producer is `pkgs/pkgs/pkgs.py`.
- **Fixtures:** `{pkgs-root}/tui-fixtures/`, holding JSON envelopes, JSONL streams and a fake `bin/pkgs`.
- **Golden renders:** `{pkgs-root}/tui-rust/tests/golden/*.txt`: all, compact, recent, diff, dups, help, wide, ascii_*, empty, adapter_error, snapshot_prompt and others. They are a ready-made acceptance suite: render headless with `tui::dump` and diff against them.
- **Main screen** (from compact.txt): a tab bar (All / Recent 7d / Diff / Dups, plus a "● live" clock), a filter line, and a rounded bordered table titled "Packages" with "sort name ▲". It has columns NAME / VERSION / SOURCE / INSTALLED, a `▌` highlight bar, `…` truncation, and a scrollbar `┃│`. There are 499 rows.
- **Feature inventory:** complete, 220 lines with file:line evidence, at `spike/agents/pkgs-tui-inventory.md`. Read it before planning. The headlines:
  - The real UI is three rounded panels (Sources, Packages, Details), not the single box mocked in SPEC-tui.md:90-116.
  - Only `Block`, `Clear`, `Paragraph` and `Wrap` are used. The table and scrollbar are hand-drawn. Layout uses only Length, Min and Percentage.
  - Colour depths: Rgb, Ansi16 or Mono.
  - The goldens are Mono plain text with trailing spaces trimmed; colour is not snapshotted.
  - Performance budget: ≤16 ms per filter keystroke at 2000 rows, first frame ≤100 ms. The Rust version itself misses the first-frame target (201–255 ms).

## Hard parts to expect (from measurements)

- **JSON parsing in pure bash:** no `jq` (D6, what zero-dep means). Parsing a JSON envelope with 499 packages needs a hand-written bash parser. Profile it early, because per-character bash loops cost about 1–3 µs per operation. Check whether the pkgs CLI can emit a bash-friendly format (TSV/JSONL), and read SPEC-pkgs.md first.
- **Fuzzy filter** (fuzzy.rs) over 499 rows on every keystroke: per-character bash matching is slow. Consider glob prefiltering, e.g. `[[ $name == *a*b*c* ]]` as a cheap subsequence test.
- **Streaming/live updates** (JSONL, "● live"): needs a FIFO or coproc polled with `read -t 0`; bash has no threads.
- **Clipboard** (clipboard.rs): OSC 52 is possible in pure bash. External tools would break D6 (what zero-dep means).

## Working rules carried over

- Use subagents for read-heavy or parallel work. Every agent writes a results file and a log with a status block under `spike/agents/`.
- Put long runs' output in files under `spike/results/`; never pipe them into head or tail.
- No `$(`/pipes in core hot paths (D4): the lint is in notes.md.
- Every `.py` is a PEP 723 uv script.
- Don't commit; there's no repo.
- Report concisely, with absolute paths.

## Suggested skills

- `mattpocock-skills:prototype`: throwaway spikes for unknowns such as the bash JSON parser and the fuzzy-filter cost.
- `mattpocock-skills:tdd`: drive widgets against the golden renders (red/green on `tui::dump` vs `tests/golden/*.txt`).
- `mattpocock-skills:codebase-design`: shape the widget and layout API (deep modules, where the seams go) before writing many widgets.
- `mattpocock-skills:grilling`: stress-test the plan for what to copy and what to drop before building.
- `zyxoas:findings`: record parity gaps (feature not reproducible, or too slow) as numbered findings.
- `zyxoas:ground-truth`: re-probe workspace state at the start, since the user edits live.

## Update, 04 December 2026 (later): the pkgs-tui spike is under way

This supersedes "Known gaps in the core" above where they overlap.

- **Library (core.sh), added and tested.** `test_widgets.sh` passes 17/17. Snapshot from before these changes: `core_v3.sh`.
  - `tui::sty` / `tui::patch`: structured styles.
  - Line builder: `tui::ln`, `ln_add`, `ln_pad`, `ln_fit W PAD [FROM]`, `ln_add_left`, `ln_patch`, `ln_put`.
  - `tui::split`: L/P/M layout (D2, integer greedy layout solver).
  - `tui::block` + `block_title`, `tui::fill`, `tui::vscroll`.
  - `tui::key`: full escape parsing and UTF-8 reassembly.
  - `TUI_CURSOR`: terminal cursor placement.
  - `tui::base64` / `tui::osc52`: clipboard.
  - Recorded in notes.md.
- **App** (`spike/pkgs/`):
  - `ui.sh`: port of ui.rs. Covers header, filter, sidebar, table, details (bottom dock and wrapped right dock), footer hints and the help overlay. Diff, Dups and confirm are not ported.
  - `app.sh`: state, keys for filter/table/sidebar, sort cycle, views all/recent, source toggles, OSC 52 copy, toasts.
  - `pkgs-tui.sh`: interactive main. It takes `--jsonl FILE` or runs `pkgs list --jsonl` once.
  - `golden.sh`: headless diff against 6 goldens; outputs go to `results/golden/`.
  - `bench_ui.sh`: keystroke→frame timing, perf.rs keys at 499 and 2000 rows.
- **Model layer** (`pkgs/model.sh`): delegated to a background agent that is still running. Files: `agents/pkgs-model.md` and `agents/pkgs-model.log.md`.
  - Interface contract: PK_* arrays, SRC_*, `pk::load_jsonl`, `pk::sort KEY REV` → PK_ORDER, `pk::filter Q VIEW` → PK_VIS / PK_VIS_N / PK_HITBIN / PK_CNT_*, `pk::positions`, and the time functions.
  - Agent finding: `extra` keys render sorted (serde_json `Map` is a BTreeMap), not in JSON order.
- **Last measured:** `results/golden-run1.log`. Load+init of the 499-package fixture takes 28–33 ms. All 6 goldens fail only because `pk::sort`/`pk::filter` didn't exist yet.
- **Stub-data smoke render** (`results/smoke-ui.log`) is correct across the all, filter, recent, sidebar-focus and help states. One bug was found and fixed (column globals assigned as strings).
- **Next:**
  1. When `model.sh` is complete, run `pkgs/golden.sh > results/golden-runN.log` and fix the diffs.
  2. Run `pkgs/bench_ui.sh > results/bench-ui.log`; the budget is ≤16 ms per keystroke at 2000 rows.
  3. Drive `pkgs-tui.sh` in a pty (`script` + `screen.py`).
  4. Append the results to notes.md.
- **Not attempted:** diff/dups views, refresh/live streaming, the snapshot prompt, mouse, the wide golden (it needs spec fixtures with duplicates).

## Update 2, 04 December 2026: spike results

- model.sh delivered: `test_model.sh` passes 171/171, run both plainly and under `set -u`; see agents/pkgs-model.md.
- Goldens: 6/6 pass.
- The app runs in a pty against the fixture and against real `pkgs`.
- Speed misses budget: navigation 7–30 ms; a filter keystroke takes 117–154 ms at 2000 rows; the first frame takes 0.75 s.
- notes.md, section "pkgs-tui spike: results", has the full numbers, the profile and the remaining levers.
