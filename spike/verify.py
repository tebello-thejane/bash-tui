#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = ["pyte>=0.8.2"]
# ///
"""Replay a scenario's byte stream through the pyte VT emulator and compare
every cell (glyph, fg, bg, bold) with the final back buffer bash-tui holds.

usage: ./verify.py DIR SCENARIO W H
       ./verify.py --same DIR SCENARIO_A SCENARIO_B W H
         (replay both streams; every cell of the two final screens must match)
"""
import sys
from pathlib import Path

import pyte

if sys.argv[1] == "--same":
    d, a, b, W, H = Path(sys.argv[2]), sys.argv[3], sys.argv[4], int(sys.argv[5]), int(sys.argv[6])
    screens = []
    for scn in (a, b):
        s = pyte.Screen(W, H)
        pyte.ByteStream(s).feed((d / f"{scn}.stream").read_bytes())
        screens.append(s)
    bad = 0
    for y in range(H):
        for x in range(W):
            p, q = screens[0].buffer[y][x], screens[1].buffer[y][x]
            if (p.data, p.fg, p.bg, p.bold) != (q.data, q.fg, q.bg, q.bold):
                bad += 1
                if bad <= 10:
                    print(f"DIFF y={y} x={x}: {a}={p.data!r} {p.fg}/{p.bg}  {b}={q.data!r} {q.fg}/{q.bg}")
    print(f"{a} vs {b}: {W}x{H} mismatches={bad}")
    sys.exit(1 if bad else 0)

d, scn, W, H = Path(sys.argv[1]), sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
stream = (d / f"{scn}.stream").read_bytes()
rows = (d / f"{scn}.rows").read_bytes().split(b"\n")[:H]
styles = (d / f"{scn}.styles").read_bytes().split(b"\n")[:H]
sgr = dict(
    line.split(b"\t", 1) for line in (d / f"{scn}.sgr").read_bytes().splitlines() if line
)


def expect_style(params: bytes):
    p = [int(x) for x in params.decode().split(";")]
    fg, bg, bold, i = "default", "default", False, 0
    while i < len(p):
        if p[i] == 0:
            fg, bg, bold = "default", "default", False
        elif p[i] == 1:
            bold = True
        elif p[i] in (38, 48) and p[i + 1] == 2:
            col = "{:02x}{:02x}{:02x}".format(*p[i + 2 : i + 5])
            fg, bg = (col, bg) if p[i] == 38 else (fg, col)
            i += 4
        i += 1
    return fg, bg, bold


screen = pyte.Screen(W, H)
pyte.ByteStream(screen).feed(stream)

bad = 0
for y in range(H):
    cells = [rows[y][k : k + 4] for k in range(0, len(rows[y]), 4)]
    assert len(cells) == W, (y, len(cells))
    for x, cell in enumerate(cells):
        glyph = cell.replace(b"\x01", b"").decode()
        sid = styles[y][x * 2 : x * 2 + 2]
        fg, bg, bold = expect_style(sgr[sid])
        got = screen.buffer[y][x]
        # pyte stores a wide char's second column as "" — our placeholder strips to ""
        ok = got.data == (glyph if glyph else "") and (glyph == "" or (got.fg, got.bg, got.bold) == (fg, bg, bold))
        if not ok:
            bad += 1
            if bad <= 10:
                print(f"MISMATCH y={y} x={x}: want {glyph!r} {fg}/{bg}/{bold}  got {got.data!r} {got.fg}/{got.bg}/{got.bold}")
print(f"{scn}: {W}x{H} cells={W*H} stream={len(stream)}B mismatches={bad}")
sys.exit(1 if bad else 0)
