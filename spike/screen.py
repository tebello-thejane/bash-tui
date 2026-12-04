#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = ["pyte>=0.8.2"]
# ///
"""Replay a captured terminal byte stream (up to the last alt-screen exit) through
pyte and print the final screen as text.

usage: ./screen.py CAPTURE W H
"""
import sys
from pathlib import Path

import pyte

data = Path(sys.argv[1]).read_bytes()
W, H = int(sys.argv[2]), int(sys.argv[3])
cut = data.rfind(b"\x1b[?1049l")
if cut != -1:
    data = data[:cut]
screen = pyte.Screen(W, H)
pyte.ByteStream(screen).feed(data)
for line in screen.display:
    print(line.rstrip())
