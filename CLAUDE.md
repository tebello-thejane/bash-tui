# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

`README.md` covers purpose, requirements and the public API. All code is under `spike/`.

## Commands

There is no build step or configured linter.

```bash
spike/test_widgets.sh                          # headless component checks; no case filter

# Render correctness and timing. Args: OUTDIR [W H FRAMES REPS]; this is a quick run.
spike/run_all.sh spike/results/run-local 80 24 4 1

# One scenario (idle dash half grad ehalf egrad), then check it. OUTDIR must exist.
spike/scenarios.sh dash 80 24 4 OUTDIR
spike/verify.py OUTDIR dash 80 24

# pkgs-tui; all need PKGS_ROOT, a checkout of the separate pkgs repo
export PKGS_ROOT=/path/to/pkgs
spike/pkgs/golden.sh                           # all golden renders
spike/pkgs/golden.sh help                      # one: all all_filter_rg all_end recent compact help
spike/pkgs/test_model.sh                       # full model suite, run plain and under set -u
spike/pkgs/test_model.sh --suite               # one pass, no log written
spike/pkgs/bench_ui.sh                         # keystroke-to-frame timings
```

- `golden.sh` exits 0 even when cases fail: read its `pass N fail N` line. Diffs land in `spike/results/golden/`.
- `test_model.sh` (without `--suite`) and `bench_model.sh` overwrite tracked logs in `spike/results/`.
- `verify.py` handles only `idle dash half grad`. Check the encoded variants with `verify.py --same OUTDIR half ehalf W H` (or `grad egrad`).
- To check an interactive run, capture it in a pty with `script`, then print the final screen with `spike/screen.py CAPTURE W H`.

## Core library (`spike/core.sh`)

`core_v1.sh` and `core_v3.sh` are frozen snapshots kept for comparison; edit only `core.sh`.

**Buffer format.** The library exports `LC_ALL=C`, so every offset is a byte offset. A row is two strings:

- glyphs: 4 bytes per cell, the UTF-8 character padded with `\x01`. A cell of four `\x01` is the placeholder that must follow a wide character.
- styles: 2 bytes per cell, an interned style id that maps to absolute SGR parameters.

**Frame pipeline.** Drawing calls only record ops: each is appended to its row's key (`TUI_KEY`) and op list. `tui::flush` skips any row whose key equals last frame's, replays the others into the back buffer (`_render_row`), diffs them against the front buffer, and emits style runs (`_emit`) in one `printf`. Consequences:

- Everything that affects a row's appearance must be in its key, or the row will not repaint.
- `\x02` and `\x03` delimit op fields, so `tui::put` strips them from text.
- `tui::put_encoded` bypasses the cell buffer for canvas-like content that changes every frame. Its cells carry the reserved style id `\x7f\x7f`, and flush redraws later overlapping ops on top.

**Conventions.**

- Functions return through `REPLY` (and `REPLY_W` for width), which the next `tui::` call may overwrite: save it at once.
- Other results go to globals: `tui::split` sets `TUI_SPLIT` (offset, length pairs), `tui::key` sets `TUI_K`, and the `ln_*` builders work on one current line (`TUI_LC`, `TUI_LS`, `TUI_LW`).
- `_splice`, `_render_row` and `_emit` read and write their callers' locals through dynamic scope.

## Hot-path rules

- No `$(…)`, pipes or external commands in anything called per frame, per key or per row. The one exception in `core.sh` is `stty` at init and restore.
- Every expansion copies the whole variable, so `${row:off:len}` costs O(length of row). Do not walk a long string cell by cell; split it into an array (patsub, then `IFS`).
- `[[ =~ ]]` recompiles its regex on every call (about 23 µs). Prefer globs and `case`.
- Indexed arrays are linked lists, so random access is slow. Use associative arrays for lookups that are not in order.
- Whole-set substitution with extglob patterns is quadratic.

## pkgs-tui (`spike/pkgs/`)

A port of the Rust/Ratatui TUI in `$PKGS_ROOT/tui-rust`, which is the reference for behaviour. `spike/agents/pkgs-tui-inventory.md` lists its features with source locations.

- `model.sh` (`pk::`, globals `PK_*` and `SRC_*`): JSONL parser, sort, fuzzy filter and time formatting. Packages are parallel arrays indexed by row. `pk::sort` sets the order; `pk::filter` produces the visible rows, `PK_VIS`.
- `app.sh` (`app::`, `A_*`): state and key handling. `app::rebuild` re-sorts, filters and restores the selection; call it after changing anything that affects the visible rows.
- `ui.sh` (`ui::`, `S_*` styles, `G_*` glyphs): draws a frame from that state. Built lines are memoised under a key naming everything they show, so a new visual input must be added to the key.
- `pkgs-tui.sh`: argument parsing and the event loop. It runs under `set -u`, so the model must too.

Source order is `core.sh`, `model.sh`, `app.sh`, `ui.sh`. `oracle_model.py` is an independent Python version of the model, used only by the tests.

## Project records

- `spike/notes.md` is an append-only log of measurements and decisions: add dated entries, never rewrite old ones. Check it before trying an optimisation, as several have already been measured and rejected.
- `spike/HANDOFF.md` defines the D-codes used in comments and notes (for example, D2 is the integer greedy layout solver). Its early sections are out of date; its updates at the end and `notes.md` take precedence.
- Benchmark output goes in `spike/results/`. Recordings, captures and golden renders there are git-ignored; the renders come from a private fixture, so keep them out of commits.
