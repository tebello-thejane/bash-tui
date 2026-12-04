#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = ["pyte>=0.8.2"]
# ///
"""Print fg/bg/bold of chosen cells of a pty capture's final screen.
usage: ./colors.py CAPTURE W H ROW:COL ..."""
import sys
from pathlib import Path
import pyte
data = Path(sys.argv[1]).read_bytes()
cut = data.rfind(b"\x1b[?1049l")
data = data[:cut] if cut != -1 else data
W, H = int(sys.argv[2]), int(sys.argv[3])
s = pyte.Screen(W, H); pyte.ByteStream(s).feed(data)
for rc in sys.argv[4:]:
    r, c = map(int, rc.split(":"))
    ch = s.buffer[r][c]
    print(f"{r}:{c} {ch.data!r} fg={ch.fg} bg={ch.bg} bold={ch.bold}")
