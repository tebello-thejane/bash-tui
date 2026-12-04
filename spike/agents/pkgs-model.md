# pkgs model layer (pk::) results

Files (all absolute):
- spike/pkgs/model.sh (library, bash 5.2 builtins only)
- spike/pkgs/test_model.sh -> spike/results/pkgs-model-tests.log
- spike/pkgs/bench_model.sh -> spike/results/pkgs-model-bench.log
- spike/pkgs/oracle_model.py (PEP 723 uv script, verification only: independent Python re-implementation used by the tests)
- Log: spike/agents/pkgs-model.log.md

## Deviations from the brief (read first)

D1. `PK_EXTRA` is in SORTED key order (bytewise), not JSON order. serde_json 1.0.154 is built without
`preserve_order` here (Cargo.lock lists itoa, memchr, serde, serde_core, zmij; no indexmap), so the Rust
`Map` is a BTreeMap and ui.rs lists extra keys sorted. Evidence: golden recent.txt:26 shows
"features: – · profile: release · target: …" while the fixture's JSON order is profile, target, features.
Nested objects inside `extra` are sorted the same way; a duplicate key keeps the later value.

D2. Budget missed: a filter keystroke at 2000 rows costs 10 to 22 ms in this model (budget 16 ms; the
Rust budget also covers rendering). See the bench table. Details and what was tried are below.

D3. Load is slow: `pk::load_jsonl` of the 499-row fixture takes about 0.63 s (1.3 ms per row); a
2000-row envelope takes 2.3 s. The UI must load before the first frame or load per source event.

Additive (not in the brief, safe to ignore): `SRC_STATE` (pending|done|error|unavailable|disabled|stale),
`SRC_ROWS` (rows held per source), `RUN_ID`, `PK_TOTAL` (rows after mask and view, before the query),
`PK_ERR` (message after a failed load), `PK_NONE` (the "–" placeholder; set it to "-" BEFORE load for
--ascii).

## Interface as built

Load (all fill the arrays below; status 0 ok, 1 malformed or unreadable, 2 schema mismatch; `PK_ERR` set on 1/2):
- `pk::load_jsonl FILE`: replays start/source/end events as app.rs does (rows in source-event order; a source
  reported twice replaces its rows; an errored source leaves its rows alone). On a malformed line the rows
  loaded so far are kept and `PK_ERR="malformed line: <first 60 bytes>"`. Schema 2 gives
  `PK_ERR="pkgs schema 2, this TUI speaks 1"`.
- `pk::load_envelope FILE` (stretch, done): a `pkgs list --json` document; every package kept, sources get
  `SRC_STATE=stale`.
- Row arrays (index 0..PK_N-1): `PK_NAME PK_VER PK_HASVER PK_SRC PK_SCOPE PK_PATH PK_BINS`(US-joined)
  `PK_TS PK_EPOCH PK_BASIS PK_REQ PK_ORIGIN PK_RM PK_UP PK_INFO PK_EXTRA`(key US value, joined by RS,
  flat_value rendering, no tilde) `PK_ID PK_LNAME PK_LBINS`. `PK_N`.
- Sources (start-event order): `SRC_N SRC_ID SRC_LABEL SRC_AVAIL SRC_ENABLED SRC_COUNT SRC_DUR SRC_ERR`;
  `RUN_GENERATED RUN_EXIT`.
- Separators: `US=$'\x1f'`, `RS=$'\x1e'`.

Time (REPLY convention, status 1 when invalid):
- `pk::set_now ISO` (sets `PK_NOW`; `PK_NOW` is also assignable), `pk::epoch ISO`, `pk::relative EPOCH`
  ("now", "5m ago", "47h ago", "6d ago", "3mo ago", "2y ago"), `pk::absolute ISO` ("23 Sep 2026 10:44"),
  `pk::absolute_short ISO` (" 3 Sep 09:04"), `pk::recency EPOCH` (0 day, 1 week, 2 month, 3 older),
  `pk::hhmm ISO` (chars 11..15 of the raw stamp, the live badge).

Sort: `pk::sort KEY REV` with KEY in name|version|installed|source, REV 0|1 -> `PK_ORDER` (row indices).
Name ties break by raw name then source then original index. Installed is newest first at REV=0; rows
without a value stay last in both directions (version too). Keys are cached per load: a repeat call at 499
rows costs 1.3 ms (name), 6 ms (installed), 8 ms (source), 45 ms (version); the first call after a load
costs 47 to 136 ms.

Filter: `pk::filter QUERY VIEW` (VIEW all|recent) -> `PK_VIS` (row indices), `PK_VIS_N`, `PK_HITBIN`
(sparse: `PK_HITBIN[row]` exists only when a bin beat the name; value is the original-case bin text),
`PK_CNT_ALL`, `PK_CNT_RECENT` (header counts: source mask applied, query ignored), `PK_TOTAL`. Reads
`SRC_ON[id]` (0 hides a source; missing = shown), `PK_WINDOW` (seconds; empty or "all" = no limit),
`PK_NOW`, `PK_ORDER` (sorted by name automatically when unset). Rank Exact < Prefix < Substring <
Subsequence over name and bins; name wins ties; within a rank the `PK_ORDER` order is kept. The query is
trimmed and lowered. Typing a character narrows the previous candidate set; any change of view, window,
now, sort or source mask rebuilds the base (signature check), so callers need no invalidation call.

Positions: `pk::positions TEXT QUERY` -> REPLY "i j k" (character indices; contiguous run for a
substring, else the greedy leftmost subsequence), status 1 and REPLY '' when no match.

`set -u`: every local is initialised and optional globals use `${x-}`. test_model.sh runs the whole suite a
second time under `bash -u`.

## Tests

`spike/pkgs/test_model.sh`: 171 checks per pass, two passes (default and
`set -u`): pass 171, fail 0 in each (log lines "SUMMARY pass=171 fail=0 total=171" twice, then
"overall: pass1 exit 0, pass2 exit 0"). Coverage: ported timefmt.rs tables (parse, relative, absolute, recency);
fuzzy.rs rank and positions tables, match_row bins, name-wins-tie; sort.rs tables and the version_cmp table
(through `pk::sort version`); goldens (name order first/last 12, rg filter 54 rows with hit bins, recent
33 rows, header counts 499/33); all 16 fields of 499 rows identical to the Python oracle; filter order
identical to the oracle for 13 queries; typing char by char equals a cold filter at every step; backspace;
source mask; window; escapes (BMP, surrogate pairs, lone surrogates, \u0000, backslash runs); whitespace
tolerance; unknown nested fields; adapter-error, malformed, schema-2 and empty fixtures; envelope-full.

The tests found one real defect after the first run: version sort keys were not invalidated on reload
(stale `_VK_OK`); fixed in `pk::_invalidate`.

## Bench (this box: an empty `for` iteration costs 1.3 us; bash 5.2.21, LC_ALL=C)

| What | Result |
|---|---|
| load_jsonl jsonl-full.txt (499 rows), 3 runs | 636, 634, 672 ms |
| load_envelope, 2000 rows (perf.rs replica) | 2.3 s |
| sort, 499 rows, first call after load | name 47, installed 51, source 54, version 129 ms (reversed: 62, 50, 57, 136) |
| sort, 499 rows, repeat | name 1.3, installed 6, source 8, version 45 ms |
| filter 499 rows, p / pk / pk1 / pk1t | 8.8 / 6.8 / 1.2 / 0.9 ms (worst 10.1 ms) |
| filter 2000 rows, p / pk / pk1 / pk1t | 19.4 / 20.6 / 18.5 / 10.1 ms best; worst 21.5 / 22.4 / 19.8 / 11.0 ms |
| filter 2000 rows, cold full query pk1t | 15 ms |
| filter, clear query, 2000 rows | 2.6 ms |

Budget: 16 ms per keystroke at 2000 rows. Missed on three of the four keystrokes (p, pk, pk1 touch 1271 to
2000 rows each; the perf.rs query is the worst case because every name starts with "package-").

Tried, in order (numbers are the worst of p/pk/pk1/pk1t at 2000 rows):
1. First version, per-row `((rn < k)) && [[ ... ]]` chains plus candidate narrowing and rank lower bounds: 59 ms.
2. Position-ordered mirror arrays (so lookups are sequential; bash arrays are linked lists): 60 ms. No gain;
   the cost is command dispatch (about 1 us per simple command on this box), not lookup.
3. One `case` per rank decision instead of test chains: 35 ms.
4. Name-only fast path when no bin of any row can match (one test over the joined bins string): 22 ms.
   This is what the perf.rs query hits. Queries that do match bins (for example "1") take the 35 ms path.
5. Discarded: whole-set patsub with extglob (`${S//\x03*([!\n])"$q"*([!\n])/&\x02}`) took 23 s on 78 KB
   (quadratic); per-element `${A[@]/#!(*"$q"*)$ET/}` costs 1.5 to 3.5 ms per pass over 2000 elements, which
   is no cheaper than the loop once three or more passes are needed.

Remaining floor: about 5 commands per row (loop, index read, case, two appends) at 1 us each, plus array
copies. Under 16 ms at 2000 rows needs either a faster box, a debounce of one frame on typing, or ranking
only until the visible window is full (counts still need a full pass). That is a UI decision.

## Known semantic gaps

- Lowercasing is ASCII only (LC_ALL=C); Rust lowercases Unicode, so "É" vs "é" differs.
- Byte-wise subsequence for non-ASCII queries; `pk::positions` counts characters correctly.
- Numbers in `extra` render as their raw JSON text; Rust re-serialises (an exponent float such as 1e2 would print as 100.0).
- Fallback `PK_ID` (no `instance_id`) is `name US path US extra` text, not serde JSON; it is unique and stable, not identical to `Package::key()`.
- `\u0000` and lone surrogates become U+FFFD. Not checked against serde_json (cargo not run): it may instead reject the line or keep the NUL.
- A `\x01` byte inside a name would confuse the version key (assumed absent).
- Whitespace trim of the query is ASCII only.
- `PK_NONE` must be set before the load when `--ascii` is wanted (it is baked into `PK_EXTRA`).
- No Unicode-aware column widths: layout is the UI's job.
