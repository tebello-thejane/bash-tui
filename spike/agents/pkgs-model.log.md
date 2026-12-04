# pkgs-model log

## Status
- Done: model.sh (time, reader, load_jsonl/load_envelope, 4 sorts, filter, positions); set -u safe; oracle_model.py field dump identical (499 rows x 16 fields); test_model.sh 171/171 in both passes (default and set -u); bench_model.sh; results file agents/pkgs-model.md; notes.md section
- In progress: nothing
- Next: hand back to the caller
- Discarded hypotheses: regex-window JSON reader (regcomp 23 us per match); `[!US]*` glob for per-bin subsequence (false cross-bin matches); position-ordered mirror arrays as a speed-up (no gain, dispatch cost dominates); whole-set patsub/extglob bulk filtering (23 s on 78 KB, quadratic); per-element array patsub (1.5-3.5 ms per pass, no cheaper than the loop)

## Evidence
- 04 Dec 2026: serde_json 1.0.154 deps in Cargo.lock = itoa, memchr, serde, serde_core, zmij (no indexmap) -> `Map` is BTreeMap -> `extra` keys render SORTED, not in JSON order. Golden recent.txt line 26 shows "features: – · profile: release · target: …" while fixture JSON order is profile,target,features. DEVIATION from the brief ("in JSON order"): PK_EXTRA sorted by key bytewise.
- ui.rs:1311 flat_value(val, g.none): none = "–" (unicode glyphs) / "-" (ascii) (theme.rs:348,375).
- app.rs on_source: rows appended in source-EVENT order (not start order); error source -> rows untouched.
- compute(): counts.all = rows whose source is checked; counts.recent = of those, in_window (ts present and ts >= now - secs; future counts). Counts ignore query and view.
- ui.rs:272: live badge shows data_stamp[11..16], i.e. raw generated_at chars 11-15, not the clock.
- Rank monotonicity: extending a query never improves rank and never adds matches -> incremental narrowing is valid.
- Probe: `${big:off:n}` on a 166 KB string costs ~260 us per call (O(len)); on a 300 B string ~1.6 us. => parser must work on a small window (<=1.5 KB), refilled from 16 KB chunks of the line. (bash 5.2.21, LC_ALL=C)
- Probe: printf '\U%08x' emits UTF-8 under LC_ALL=C (303 251 for U+00E9). `${x//?/*\\&}` yields `*\a*\b*\c` (patsub works by default).
- Probe: `IFS='"' read -ra` splitting works but rejected (per-segment state machine too slow).
- 04 Dec 2026: bugs found by oracle/smoke: string `+=1` on non-integer locals (merge sort i/j, counts) -> declared -i; `_T` clobbered by nested handlers -> captured as local t.
- 04 Dec 2026: oracle_model.py filter rg == bash PK_VIS (54 rows, diff empty); golden says "54 of 499".
- 04 Dec 2026: printf with a backslash-u escape under LC_ALL=C emits the escape text literally (origin "latest/stable/\u2026" came out unescaped; oracle diff caught it). Fixed: UTF-8 encoded by hand in pk::_unescape (printf octal bytes). Verified bytes 61 e2 80 a6 62 f0 9f 98 80 c3 a9 41 ef bf bd 78.
- 04 Dec 2026: oracle dump diff now empty: 499 lines, 16 fields.
- 04 Dec 2026: test_model.sh found stale version keys after a reload (_VK_OK not reset in _invalidate); fixed.
- 04 Dec 2026: filter speed at 2000 rows (perf.rs replica, worst of p/pk/pk1/pk1t): 59 ms -> (mirrors) 60 -> (case per rank) 35 -> (name-only fast path) 22 ms. Budget 16 ms missed. Load 0.63 s for 499 rows.
- 04 Dec 2026: ran pkgs/golden.sh once to see whether the model side was right: header and count lines match the goldens ("All 499 Recent 7d 33", "54 of 499 packages"); all six cases FAIL on panel content, which is UI work (not mine). It rewrote spike/results/golden/*.txt and *.diff (same deterministic content the caller's run would produce).
- Final: tests spike/results/pkgs-model-tests.log (SUMMARY pass=171 fail=0 twice); bench spike/results/pkgs-model-bench.log.
