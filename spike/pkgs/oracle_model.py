#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# ///
"""Independent oracle for pk:: model tests: re-implements the Rust semantics with Python's json
and writes expected values to a text file (one record per line) that test_model.sh diffs
against the bash model. Not part of the library; verification only."""
import json, os, sys, re, functools

FIX = os.environ.get("FIXTURE") or os.path.join(os.environ["PKGS_ROOT"], "tui-fixtures", "jsonl-full.txt")
NONE = "–"


def flat(v):
    if v is None: return NONE
    if isinstance(v, str): return v if v else NONE
    if isinstance(v, bool): return "true" if v else "false"
    if isinstance(v, (int, float)): return json.dumps(v)
    if isinstance(v, list): return NONE if not v else ", ".join(flat(x) for x in v)
    return ", ".join(f"{k}={flat(x)}" for k, x in sorted(v.items(), key=lambda kv: kv[0].encode()))


def load():
    rows, srcs = [], []
    for line in open(FIX, encoding="utf-8"):
        e = json.loads(line)
        if e["event"] == "start":
            srcs = [s["id"] for s in e["sources"]]
        elif e["event"] == "source":
            if e["source"]["id"] not in srcs: srcs.append(e["source"]["id"])
            if e["source"].get("error") is None:
                rows = [r for r in rows if r["source"] != e["source"]["id"]] + e["packages"]
    return rows


def epoch(ts):
    from datetime import datetime
    if not ts: return ""
    return str(int(datetime.fromisoformat(ts).timestamp()))


def dump(rows):
    out = []
    for r in rows:
        c = r.get("commands") or {}
        ex = r.get("extra") or {}
        extra = "\x1e".join(f"{k}\x1f{flat(ex[k])}" for k in sorted(ex, key=lambda k: k.encode()))
        f = [r["name"], r.get("version") or "", "1" if r.get("version") is not None else "0", r["source"],
             r.get("scope") or "", r.get("path") or "", "\x1f".join(r.get("bins") or []),
             r.get("installed_at") or "", epoch(r.get("installed_at")), r.get("installed_at_basis") or "",
             "1" if r.get("requested", True) else "0", r.get("origin") or "", c.get("remove") or "",
             c.get("upgrade") or "", c.get("info") or "", extra]
        out.append("\t".join(x.replace("\n", "\\n") for x in f))
    return out


def rank(q, c):
    q = q.lower(); c = c.lower()
    if not q or len(c) < len(q): return None
    i = c.find(q)
    if i >= 0:
        return 0 if (i == 0 and len(c) == len(q)) else (1 if i == 0 else 2)
    n = 0
    for ch in c:
        if n < len(q) and ch == q[n]: n += 1
    return 3 if n == len(q) else None


def row_rank(q, name, bins):
    best = rank(q, name)
    for b in bins:
        if best == 0: break
        r = rank(q, b)
        if r is not None and (best is None or r < best): best = r
    return best


def filt(rows, order, q):
    keyed = []
    for i in order:
        r = row_rank(q, rows[i]["name"], rows[i].get("bins") or [])
        if r is not None: keyed.append((r, i))
    keyed.sort(key=lambda t: t[0])  # stable
    return [i for _, i in keyed]


if __name__ == "__main__":
    rows = load()
    mode = sys.argv[1]
    if mode == "dump":
        print("\n".join(dump(rows)))
    elif mode == "filter":  # name order then query -> indices
        order = sorted(range(len(rows)), key=lambda i: (rows[i]["name"].lower().encode(), rows[i]["name"].encode(), rows[i]["source"].encode(), i))
        print(" ".join(map(str, filt(rows, order, sys.argv[2]))))
