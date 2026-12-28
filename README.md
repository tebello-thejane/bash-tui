# bash-tui

A terminal UI library in pure bash, aiming at [Ratatui](https://ratatui.rs)-level features. The only external command it uses is `stty`.

It is a showcase of how far bash can go, not a tool for production scripts. The code is a spike: everything lives under `spike/`, and the API may change.

## Requirements

- bash 5.2 or later (the text encoder depends on `patsub_replacement`)
- a truecolor terminal, ideally with synchronised update (`?2026`)
- `stty`

The checks that replay output through a terminal emulator also need [uv](https://docs.astral.sh/uv/).

## Try it

```bash
spike/demo.sh
```

`↑`/`↓` move the selection, `+`/`-` change the gradient height, `p` toggles a popup, `q` quits.

## Use it

Source `spike/core.sh`. Drawing is immediate mode: rebuild the whole frame each time, and `tui::flush` writes only what changed.

```bash
#!/usr/bin/env bash
source spike/core.sh || exit 1

tui::init                                   # restores the terminal on exit
tui::rgb 120 200 255; accent=$REPLY         # functions return through REPLY

while [[ ${TUI_K-} != q ]]; do
  tui::poll_resize
  tui::clear
  tui::block 0 0 "$TUI_W" "$TUI_H" "$accent"
  tui::ln; tui::ln_add " Hello "; tui::block_title 0 0 "$TUI_W"
  tui::put 2 1 "last key: ${TUI_K:-none} (q quits)"
  tui::flush
  until tui::key 0.2 || (( TUI_RESIZED )); do :; done
done
```

| Area | Functions |
|---|---|
| Styles | `tui::rgb`, `tui::sty`, `tui::patch`, `tui::style` |
| Drawing | `tui::put`, `tui::put_cells`, `tui::put_encoded`, `tui::fill` |
| Styled lines | `tui::ln`, `tui::ln_add`, `tui::ln_fit`, `tui::ln_cell`, `tui::ln_put` |
| Layout and widgets | `tui::split`, `tui::block`, `tui::block_title`, `tui::vscroll` |
| Input and clipboard | `tui::key`, `tui::osc52` |
| Frame and terminal | `tui::init`, `tui::clear`, `tui::flush`, `tui::poll_resize`, `tui::restore` |

Sourcing the library exports `LC_ALL=C`, so in your own code `${#s}` counts bytes, not characters.

## The larger example: pkgs-tui

`spike/pkgs/` recreates the Ratatui front end of `pkgs`, a package inventory tool: a filterable, sortable table with source and detail panels.

```bash
spike/pkgs/pkgs-tui.sh                      # runs `pkgs list --jsonl` once
spike/pkgs/pkgs-tui.sh --jsonl FILE         # or reads a saved listing
```

Six of the original's golden renders match exactly. The diff and duplicates views, live refresh, snapshots and mouse support are not ported.

## Performance

Measured on 04 December 2026 with bash 5.2.21 under WSL2 (`spike/notes.md`):

| Case | Result |
|---|---|
| Text dashboard, 200×50 | about 8 ms per frame |
| Full-screen truecolor canvas, 200×50 | about 19 fps |
| pkgs-tui navigation, 499 rows, 120×30 | 7–30 ms per key |
| pkgs-tui filter keystroke, 2,000 rows, 200×60 | 117–154 ms |
| pkgs-tui first frame, 499 rows, 120×30 | about 0.75 s |

pkgs-tui misses its 16 ms keystroke budget at 2,000 rows.

## Tests

```bash
spike/test_widgets.sh                       # layout, line and widget checks
mkdir -p spike/results/run-local
spike/run_all.sh spike/results/run-local    # replays frames through pyte, then prints timings
```

The pkgs-tui tests also need a `pkgs` checkout, which supplies the fixtures and golden renders:

```bash
export PKGS_ROOT=/path/to/pkgs
spike/pkgs/test_model.sh
spike/pkgs/golden.sh
```

## Known limits

- Character width is estimated from byte ranges, and combining marks are dropped.
- `tui::put_encoded` does not clip at the screen edges.
- There is no 256-colour fallback, mouse input, bracketed paste or suspend/resume (Ctrl-Z) handling.

Measurements and design decisions are logged in `spike/notes.md`.
