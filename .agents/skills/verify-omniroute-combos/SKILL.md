---
name: verify-omniroute-combos
description: Use when changing the hysteresis in `meaningful_change()` (bin/scripts/omniroute-combos/omniroute-combos), or when you need to know whether the generated OmniRoute combo lists should be rewritten. Exhaustively enumerates a bounded input domain, runs the real bash+jq function, and compares its verdict against an independent jq specification.
---

# Verifying the OmniRoute combo hysteresis

## What this checks

`meaningful_change()` decides whether the timer overwrites the generated combo
lists. Two things must hold, and each of them fails visibly if it breaks:

| Property       | One sentence                                                                                                                                                       |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Stability      | A list the generator just wrote must not be rewritten when the same list is produced again, otherwise the 30-minute timer churns all three client configs forever. |
| No lost update | A change to the combo id set must always be rewritten, otherwise a model id silently disappears from opencode and dsh and model selection breaks.                  |

The harm is asymmetric and both harms are real: churn means opencode and dsh
reload model definitions every 30 minutes; a lost update means a model is gone
with no error anywhere.

## How to run it

One command, from the repository root:

```sh
bash .agents/skills/verify-omniroute-combos/run-checks.sh
```

Takes about 10-15 seconds and prints `PASS` with the number of enumerated cases,
or `FAIL` with a counterexample per disagreement. Exit codes: `0` pass, `1`
disagreement, `2` the check could not run.

Useful variants:

```sh
bash .agents/skills/verify-omniroute-combos/run-checks.sh --verbose  # ~10s, one line per case
bash .agents/skills/verify-omniroute-combos/run-checks.sh --deep     # ~20s, 1435 cases
bash .agents/skills/verify-omniroute-combos/run-checks.sh --product /tmp/variant  # check a modified copy
bash .agents/skills/verify-omniroute-combos/e2e.sh              # ~15s, full end-to-end: 25 scenarios incl. droid settings.json, unreachable-server, --print, 6-way concurrent storm, malformed-body guard (see "Write side")
```

`--product` is what makes the check testable: point it at a scratch copy to see
whether an intended change is actually observed, and to prove the check can
fail. Never edit the real script to test it.

## If you do run the generator end to end

The paths the generator writes are resolved through several independent
variables, not just `HOME`: `XDG_CONFIG_HOME` (opencode), `XDG_CACHE_HOME` (the
cache copy), `DSH_HOME` (dsh), `VIX_HOME` (vix, default `$HOME/.vix`) and
`FACTORY_HOME` (droid, default `$HOME/.factory`). Setting only `HOME` is **not**
isolation: a shell with `XDG_CONFIG_HOME` already exported keeps writing to the
real `~/.config/opencode/omniroute-combos.json`. On 2026-11-01 a test that set
only `HOME` replaced the real 49-combo list with 2 fake combos this way,
silently, with exit 0.

Both directions were re-measured on 2026-11-01. With all variables pointed into
the sandbox, the real lists kept their hashes (`9aefe860…`) and the run wrote
only sandbox paths. With `HOME` sandboxed but `XDG_CONFIG_HOME` left pointing
outside it, the opencode JSON escaped to that outside path while the other
targets stayed in the sandbox. The generator's own output names the escaped
path, so compare the printed paths against the sandbox prefix, not just the file
hashes. Note that `jcode` has no override variable at all: it is always
`$HOME/.jcode/config.toml`, so `HOME` must be sandboxed even when the XDG
variables are set.

Isolate all of them, and drop the rest of the environment so nothing leaks:

```sh
env -i HOME="$V/home" \
  XDG_CONFIG_HOME="$V/home/.config" \
  XDG_CACHE_HOME="$V/home/.cache" \
  DSH_HOME="$V/home/.dsh" \
  VIX_HOME="$V/home/.vix" \
  FACTORY_HOME="$V/home/.factory" \
  OMNIROUTE_URL=http://127.0.0.1:20997 \
  OMNIROUTE_ENV_FILE=/nonexistent \
  PATH=/home/coma/.nix-profile/bin:/run/current-system/sw/bin:/usr/bin:/bin \
  bash "$V/gen"
```

Take a hash of every real target before the run and compare afterwards; check
the output text too, since it names the paths it wrote.

## What is verified, and how

Bash plus jq has no verifier, so there is no model to check here. The check
therefore exercises the **real code with generated inputs** and compares the
result against a second, independently written statement of the same intent
(`spec.jq`). A disagreement means either the product or the spec is wrong; the
section below separates the two.

- **The real function runs.** `run-checks.sh` copies the product verbatim into a
  temporary directory, extracts the `meaningful_change()` definition with `awk`,
  loads it with `eval`, and calls it with `$tmp`/`$old` pointing at scratch
  files. The generator itself is never executed: it contacts OmniRoute and
  writes into `~/.cache/omniroute`, `~/.dsh`, `~/.config/opencode`,
  `~/.jcode/config.toml`, `~/.vix/providers.json` and
  `~/.factory/settings.json`.
- **The verdict is how the shell's `if` reads the function, not the exit code.**
  `meaningful_change` is called as `if meaningful_change "$f"; then rewrite`, so
  _rewrite_ means the shell's success and _keep_ means failure. In the function
  body, `jq -e` returning **true** (ids differ or a field moved beyond the band)
  makes the last command succeed and the function reports _rewrite_; `jq -e`
  returning **false** reports _keep_. Do not map raw exit numbers: `jq -e` uses
  `1` for a false result and `5` for a filter that crashed, and both are
  non-zero, so the exit code alone cannot name the verdict. Exit `5` in
  particular reads as _keep_, which is precisely how the fail-open below hid.
  Always assert through `if`, as both `compare_file` and `assert_corrupt` do.
- **The domain is enumerated, not sampled.** `CTX` holds eleven values per
  field: `0 1 2 3 1000 2001 4001 2000 1000000 1048576 -5 -10 9007199254740993`
  plus JSON `null`. Every contextWindow pair (old x new) is run with maxTokens
  held constant, and every maxTokens pair likewise, plus the same pairs with the
  companion combo dropped so the id check is exercised against tolerated
  resizes. `--deep` additionally interleaves both numeric fields over
  `0 1 2 3 5`, where double arithmetic is exact.
- **Boundary rows are pinned by hand.** Twenty-five `assert_verdict` cases state
  the expected verdict without consulting `spec.jq`, so a misreading shared by
  the product and the spec cannot pass silently.

### The band, precisely

`changed($a; $b)` reports a resize when `$b > $a * 2` or `$b * 2 < $a`, both
strict. So:

| Move                                        | Verdict                 |
| ------------------------------------------- | ----------------------- |
| exactly 2x (`1000 -> 2000`, `1 -> 2`)       | tolerated, not a change |
| exactly half (`2000 -> 1000`, `2 -> 1`)     | tolerated, not a change |
| just over 2x (`1000 -> 2001`)               | change                  |
| just under half (`4001 -> 2000`)            | change                  |
| the observed jitter (`1000000 <-> 1048576`) | tolerated               |
| `null -> null`                              | tolerated               |
| `null -> number`, `number -> null`          | change                  |
| `0 -> 0`                                    | tolerated               |

## Bounds and scope

In scope and exhaustively enumerated: `changed($a; $b)` and the
`meaningful_change()` body (lines 196-229 as of the sync commit below) of
`bin/scripts/omniroute-combos/omniroute-combos`. Specifically: the numeric band
over the values listed above, the non-number branch, an id set that is added to,
removed from, renamed, emptied or reordered, and both `contextWindow` and
`maxTokens`.

Deliberately out of scope, each for a reason:

- **Network behaviour** (`curl`, retry, `GET /v1/models`) and the jq
  normalisation (from `fetch_models()` through the snapshot extraction, lines
  88-138 as of the sync commit below). That code runs against a live server;
  this check never touches it. The observed retry count and stderr shape are
  recorded under "Fetch-side guard" below, but only as measurements from a local
  server, not as something `run-checks.sh` asserts.
- **File installation** (the `for target in ...` loop, the jcode config.toml
  writer, the vix `update_vix_models` writer, and the droid
  `update_factory_models` writer): atomicity, permissions, and whether all
  destinations really receive the intended bytes. Measured by hand on 2026-11-01
  (JSON/jcode) and 2026-11-06 (vix) and recorded under "Write side" below; the
  atomicity-under-concurrency half is now automated as e2e.sh S19 (a 6-way storm
  asserting integrity and self-heal) and the droid writer is covered by e2e.sh
  S1/SF1-SF5, the rest is not.
- **Consumers**: the opencode plugin
  `config/opencode/plugins/omniroute-combos.ts`, the dsh `models: !!js ...`
  expression, the jcode config.toml block, the vix omniroute `models` array in
  `~/.vix/providers.json`, and the droid omniroute `customModels` entries in
  `~/.factory/settings.json`. A correct verdict can still break a consumer.
  Measured once, live, on 2026-11-06 (no automation for this — re-do it by hand
  after touching the write side or a consumer): `opencode models` (1.19.5)
  listed all 50 expected `omniroute/` combos with zero missing, including the
  just-distributed `auto/subscription`; the real dsh profile expression
  re-evaluated dsh-style (`new Function` + `with(ctx)` + `eval` — note the
  wrapper needs a `return` for the value to escape the `with` block) returned
  the same 50 from `~/.dsh/omniroute-combos.json` (`auto/subscription`
  contextWindow 872000, `static-thrifty` default present); the real
  `~/.jcode/config.toml` block held exactly one marker pair and the 50 ids and
  parsed under `tomllib`; and vixd logged no `[providers]` fallback warning
  across restarts, i.e. the daemon parsed the generated `providers.json`
  cleanly.
- **Concurrency**: overlapping runs (a manual run during the timer; systemd
  itself never overlaps the same unit). Writes are atomic renames and every
  writer verifies against the file it read, so targets cannot corrupt — but the
  shared fixed-name `.new` intermediates used to make runs kill each other:
  measured 2026-11-06 with 6-way parallel × 5 rounds against two servers (a
  combo added between fetches), **23/30 runs failed** with
  `mv: cannot stat …new`, `install: … File exists`, and misleading
  `refusing to write` verdicts from the guards, all targets left valid
  (fail-safe but fail-loud). Fixed the same day by unique `.new.$$`
  intermediates (JSON loop, jcode, vix); re-measured 18/18 success, zero swap
  errors, one sequential run afterwards restores byte-identity across the JSON
  targets and `--check` exit 0 (a lost update can leave them briefly divergent —
  last writer per file — until the next run reconciles). One benign race remains
  by design: the fixed-name `$JCODE_CONFIG.bak` backup, where GNU `cp` refuses
  the unsafe copy
  (`cp: skipping file … as it was
  replaced while being copied`, that run exits
  1, next run heals). The storm is pinned as e2e.sh S19.
- **Negative values.** The product treats every pair of negative numbers as a
  change: with `$a = -5`, `$a * 2 = -10`, so `$b > -10` is true for every
  `$b > -10`. Context windows and token counts are never negative, so this costs
  nothing, and the check pins the current behaviour rather than calling it a
  bug.
- **Values above 2**53**. `9007199254740993` is in the domain because it is the
  first integer a double cannot represent, but its verdict depends on IEEE
  rounding rather than intent, so it is covered as a crash check, not as a
  semantic one.

## A real bug, or a modelling error?

Before reporting anything as a product bug, decide which side is wrong:

1. **Re-read the intent, not the code.** The intent is the comment block above
   `meaningful_change()` ("全出力先は同じ内容…", lines 183-193 as of the sync
   commit below): a change is "id set differs, or a size moved beyond 2x/half".
   `spec.jq` restates that comment. If the comment and the product disagree, the
   product is wrong.
2. **Reproduce the counterexample with the generator's own output shape.** Every
   combo has exactly the four keys `id`, `name`, `contextWindow`, `maxTokens`,
   ids sorted, and `source: "omniroute"`. If your case needs a shape the
   generator cannot emit (missing `name`, unsorted ids, a `combos` key that is
   not an array), you have found a modelling error.
3. **Check for a fail-open.** The function used to end in
   `jq -e ... "$old" >/dev/null 2>&1`, so a jq _crash_ on the installed file was
   read as "no change" and the rewrite was suppressed. That was a genuine
   finding and has since been fixed: `meaningful_change` now validates `$old`
   first (`type == "object" and (.combos | type) == "array"`) and returns "must
   rewrite" when that fails. Do not re-model it as a violation; the cases live
   in `assert_corrupt` at the end of `run-checks.sh`. If you add a case, the
   rule to keep in mind is that any non-zero result from `jq -e` must be
   classified by `if`, never by comparing the number. Note that a shape the
   generator cannot emit (a `combos` key that is not an array, a missing
   `combos`) no longer belongs in the differential cases: `spec.jq` reads
   `.combos // []` and would disagree by design. Those go in `assert_corrupt`
   with an explicitly written expected answer.
4. **Then check the spec.** Run the same case through `spec.jq` alone and by
   hand. If the spec disagrees with the comment, the spec is wrong and must be
   fixed toward the comment, never toward the product's behaviour.

A disagreement is only a product bug once steps 1-4 all point at the product.

### Known finding: the id-set check carries the removed-id case alone

`select($p != null)` (line 223 as of the sync commit below) is unreachable in
any way that would matter. An exhaustive search over every combination of empty,
single, pair, triple and reordered id sets with `null`, `1`, `2` and `1000` in
both numeric fields returned **zero** inputs where deleting that line changes
the verdict. The reason is that `$p == null` means the id is new, and a new id
already forces `($prev | keys) != ($next | map(.id) | sort)`. The line is
harmless documentation of intent, but it is not load-bearing, so do not
"simplify" around it assuming the id check and this filter cover different
cases; the id check covers both. Removing it cannot make the check fail, which
is why the failure demonstration below uses a different mutation.

### Former finding: an unreadable installed list never regenerated (fixed)

This used to fail open: if `$old` existed but was not valid JSON, or was JSON
without a `combos` array, jq exited non-zero, the function returned non-zero,
and the caller treated that as "already up to date". The stale file was kept, so
a corrupted cache healed only after being deleted by hand.

Confirmed end to end on 2026-11-01, not just by reading the code. Truncating the
dsh list to its first 20 bytes and running the generator gave
`1 combos, already up to date` with exit 0, and `--check` also exited 0. The
file stayed truncated. The three failing shapes were all non-zero at the jq
level: unparseable JSON (jq exit 5), empty file (4), and valid JSON with no
`combos` (5). A missing file was already detected (exit 2), so the asymmetry was
only about corrupt content, not absence.

`meaningful_change()` now validates `$old` first and returns "must rewrite" on
parse failure, printing `<path> is not a combo list; rewriting it` to stderr.
Re-measured after the fix: a truncated cache and a truncated dsh list each give
`--check` exit 2 and an apply that rewrites the file and exits 0, and the file
parses afterwards. Keep this behavior if you touch the function; the guard must
stay ahead of the hysteresis comparison, not inside it.

The guard is `jq -e 'type == "object" and (.combos | type) == "array"'`, i.e.
shape-checking, not the bare `jq -e .` it started as. The shape half is not
optional. Measured 2026-11-01 with the bare `.` guard: `{"combos":"x"}` (a
string), `{}` with no `combos` key at all, and `[]` all _pass_ `jq -e .`, then
die inside the comparison's `.combos | map(...)` with **exit 5**. `jq -e` exit 5
means "the filter crashed", but the shell's `if` cannot tell that from "verdict
false", so all three were read as **keep** and the broken file survived forever.
Only `{"combos":[]}` is supposed to be kept, and it must reach the comparison as
a real array to earn that.

So do not reason "the comparison's own map() failure covers the shapes". It does
not: it fails in a way the caller reads as the opposite answer. One guard, ahead
of the comparison, covering both validity and shape, is the design.

Coverage of the two paths, measured per destination (opencode, dsh, cache) with
the other files left healthy, one bad file at a time:

| Installed content                                          | Caught by                        | `--check`                 | apply                      |
| ---------------------------------------------------------- | -------------------------------- | ------------------------- | -------------------------- |
| truncated / empty / whitespace-only / html                 | guard (shape+validity)           | 2 + `is not a combo list` | rewrites, exit 0           |
| `null`                                                     | guard (shape+validity)           | 2 + `is not a combo list` | rewrites, exit 0           |
| `[]`, `{}`, `{"other":1}`, `{"combos":"str"}`, `5`, `true` | guard (shape+validity)           | 2 + `is not a combo list` | rewrites, exit 0           |
| `{"combos":[]}`                                            | neither (matches an empty fetch) | 0                         | no write                   |
| all three truncated at once                                | guard (shape+validity)           | 2                         | rewrites all three, exit 0 |

Everything except `{"combos":[]}` goes through the one guard. `{"combos":[]}` is
the deliberate exception: it parses, is shaped correctly, the id sets match an
empty current list, and nothing is written. An apply immediately after rewrites
is a no-op (`already up to date`).

These are pinned as `assert_corrupt` cases at the end of `run-checks.sh`, next
to the differential cases but asserted against hand-written expected answers
rather than against `spec.jq`. `spec.jq` cannot judge them: it reads
`.combos // []`, so it would call a `{"combos":"x"}` file "no ids changed" and
disagree with the product by design. One control case (a readable, in-sync file
must be kept) sits in the same block so that "always rewrite" cannot pass it.
Verified by mutation: reverting the guard to `jq -e .` makes exactly these three
fail (`{"combos":"x"}`, a document with no `combos`, and `[]`), and no other
case changes. `{"combos":{}}` survives that mutant, but only by accident:
`map(.id)` over an object yields `[]` instead of erroring, so the comparison
reaches a real "ids differ" verdict. Do not use its passing as an argument that
the shape check is unnecessary; it is a coincidence of jq's stream semantics for
objects, not a guarantee. If you change the guard, run
`.agents/skills/verify-omniroute-combos/run-checks.sh` and expect 821 cases, 0
mismatches.

## Fetch-side guard: what counts as a usable body

The guard around line 114 is
`jq -e 'type == "object" and (.data | type == "array")'`, and it is deliberately
stricter than `jq -e .`. Validity alone is not enough: `[1,2,3]`, `"string"`,
`{"no_models_key":true}`, `{"data":null}`, `{"data":{}}` and two concatenated
JSON documents are all _valid_ JSON, so `jq -e .` accepts them, and the
`.data[]` in the extraction then dies with a raw jq message and **exit 5**
instead of the intended diagnostic.

Observed on 2026-11-01 with a padded local server and every writable root
redirected (`HOME`, `XDG_CONFIG_HOME`, `XDG_CACHE_HOME`, `DSH_HOME`,
`OMNIROUTE_URL`): before the fix, four of those shapes exited `5` with
`Cannot index array with string ("data")` and similar; after the fix, all eleven
abnormal shapes exit `1` with one message, and no destination file is touched.
The extraction also pipes through `objects`, so a body like
`{"data":[1,null,"x",{...valid combo...}]}` yields the one real combo and still
exits `0`. Treat "exit 5 with a bare jq error" as a regression of this guard.

HTTP-level failures are separate: `curl -fsS` already fails on 5xx, retries
three times, and then reports `cannot reach ...`, which is also exit `1`.
Measured 2026-11-01 against a local server returning 502: **three** raw
`curl: (22) The requested URL returned error: 502` lines reach stderr (one per
attempt, not suppressed), followed by the single intended
`cannot reach ... (existing lists left untouched)` line. So stdout is empty, the
last line is the diagnostic to match on, and the count of `curl:` lines is the
retry budget. A no-listener run behaves the same with
`curl: (7) Failed to
connect ...` and takes about 12 s (2 + 4 + 6 s of backoff);
the 502 path takes about 13 s.

Automated since 2026-11-06 as e2e.sh S20 (4 shapes — html, `data` not array, two
concatenated documents, `data: []` — each asserting exit 1, the intended
diagnostic, no bare jq error and zero writes). Observed details the shape list
hides: for concatenated documents the guard's strict filter passes (both
documents are valid), the shape error never fires, and the run dies later at the
combo-count check with `refusing to write empty lists` — the concatenation is
caught by the downstream empty-list guard, not by this one. Note for assertions:
match diagnostics with `grep -qF --` (a phrase containing `{data:
[...]}` breaks
BRE matching).

## Write side: what an end-to-end run actually guarantees

These were measured on 2026-11-01 with all four roots redirected (JSON/jcode
rows), re-measured on 2026-11-06 with `VIX_HOME` added as a fifth root (vix
rows), and re-measured the same day with `FACTORY_HOME` added as a sixth root
(droid rows), so they are observations rather than claims derived from reading
the code. The automated check does not cover all of them; re-measure by running
`bash .agents/skills/verify-omniroute-combos/e2e.sh` (a fake OmniRoute server on
127.0.0.1:20997 + the same isolation recipe below, asserting every row of this
table plus the no-leak hash comparison), not by editing the real script.

| Situation                                                                           | Observed                                                                                                                                                                                                                                                                                                                                                                                                        |
| ----------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--print`                                                                           | prints the JSON, writes no file, exit 0                                                                                                                                                                                                                                                                                                                                                                         |
| First apply into an empty tree                                                      | all three JSON lists created, `config.toml` block appended, `~/.factory/settings.json` created with only `customModels`, exit 0                                                                                                                                                                                                                                                                                 |
| Apply immediately again                                                             | `1 combos, already up to date`, all files byte-identical                                                                                                                                                                                                                                                                                                                                                        |
| `--check` right after apply                                                         | exit 0, no output                                                                                                                                                                                                                                                                                                                                                                                               |
| Any destination file missing                                                        | `--check` exit 2 (`client lists are stale`), apply recreates it; for the droid target the recreate is a minimal `{"customModels": [...]}`                                                                                                                                                                                                                                                                       |
| Any destination file truncated                                                      | `--check` exit 2 plus `<path> is not valid JSON; rewriting it` on stderr; apply rewrites it (fixed 2026-11-01). The droid target instead is **skipped**: a corrupt `~/.factory/settings.json` gets a `droid: ... is not JSON with a customModels array; ... not updating droid` note and stays untouched — rewriting it blindly could destroy droid's own keys, so the failure is left loud for the user to fix |
| customModels present but not an array (droid)                                       | skipped with the same `not updating droid` note, file untouched (e2e.sh SF4)                                                                                                                                                                                                                                                                                                                                    |
| droid stale, others in sync                                                         | apply rewrites **only** `~/.factory/settings.json` (`updated the omniroute customModels in ... only`), other files byte-identical (e2e.sh SF1)                                                                                                                                                                                                                                                                  |
| `~/.factory/settings.json` is a symlink                                             | the link **target** is rewritten through `readlink -f`, the symlink itself survives, permissions are preserved (`chmod --reference`) (e2e.sh SF5)                                                                                                                                                                                                                                                               |
| vix stale, JSON/jcode in sync                                                       | apply rewrites **only** `~/.vix/providers.json` (`updated the omniroute models array in ... only`), other files byte-identical, exit 0; `--check` exits 2 while vix is stale                                                                                                                                                                                                                                    |
| `~/.vix/providers.json` missing, corrupt, or without exactly one omniroute provider | vix is skipped with a `vix: ... not updating vix` stderr note; other clients still update; exit 0 (measured 2026-11-06: a truncated providers.json during a real combo change did not stop the opencode/dsh/cache/jcode writes)                                                                                                                                                                                 |
| `~/.vix/providers.json` is a symlink                                                | the link **target** is rewritten through `readlink -f`, the symlink itself survives, permissions are preserved (`chmod --reference`)                                                                                                                                                                                                                                                                            |
| Unknown option                                                                      | exit 64 with `unknown option: --bogus`                                                                                                                                                                                                                                                                                                                                                                          |

The success message names only the opencode and jcode paths
(`updated N combos -> .../omniroute-combos.json, .../config.toml`, plus the vix
/ droid paths when they were rewritten), but the cache copy and the dsh copy are
written too. Do not read that message as the list of files touched; check the
files.

A first apply also rewrites the jcode block and reports, on stderr,
`二重定義になる models 宣言を削除した` for any `[[providers.omniroute.models]]`
table that sat outside the block. That is intended deduplication: the block
becomes the single source, and non-block content must survive verbatim (the
fixture's trailing `[tail]` section did).

The vix write replaces the omniroute provider's `models` array and nothing else:
everything outside it (provider registration, `auth_logins`, other providers,
unknown top-level keys) survived byte-exact under a
`del(.providers[] | select(.id == "omniroute") | .models)` comparison in every
2026-11-06 sandbox scenario, and the write is verified in the script itself
before the atomic `mv` (outside-models invariant + parse + models match). Combo
entries are `{spec, display_name, context_window}` with `context_window` omitted
when the snapshot value is null. vix (0.6.1, source-verified) reads the
`providers.json` registry only at daemon startup (`cmd/vixd/main.go` calls
`providers.Configure` once; no hot reload), so the array takes effect after
`systemctl --user restart vixd`. Note what the array is _for_: selection was
never blocked — thread model resolution is prefix-based (`Registry.ParseModel`
consults no catalogue), and `local: true` providers (omniroute is one) are
live-discovered by the daemon via `GET {base}/models` for the Models tab
(`internal/daemon/local_providers.go`; measured via the `providers.local_status`
RPC: reachable, 1224 live models, all 49 combos, context windows absent). What
only the static array feeds is **auto-compaction**: `maybeAutoCompact` reads
`Registry.ContextWindow(model)`, which matches the spec against the static
`models` array alone (`internal/daemon/thread.go` + `registry.go`) — an
uncatalogued model silently gets no auto-compaction, and the pre-change
hand-written window (200000 for `auto/best-coding`, really 1050000) fired the
compaction threshold ~5x early on the default model. The vix target exists to
distribute correct per-combo windows. Production evidence: the real timer run at
2026-11-06 01:18:36 JST logged
`updated the omniroute models array in /home/coma/.vix/providers.json only
(49 combos; vix は vixd 再起動で反映)`
and left the other four targets untouched (their mtimes stayed at 00:18:35);
after the restart the live `/v1/models`, the cache snapshot and the vix array
matched exactly (49 ids, `auto/best-coding` window corrected 200000 -> 1050000),
and a thread on `auto/coding:cheap` streamed `provider=omniroute status=200`.

The droid write replaces the omniroute `customModels` entries (match key:
`baseUrl` equals `$OMNIROUTE_URL/v1`) and nothing else: everything inside
`customModels` that is not omniroute-routed (user entries, earlier bases) and
every key outside `customModels` (theme, auth, unknown top-level keys) survived
verbatim under a snapshot-comparison in every 2026-11-06 sandbox scenario
(e2e.sh S1 + SF1-SF5), and the write is verified in the script itself before the
atomic `mv` (outside-customModels invariant + user-entries invariant + parse +
entries match). Combo entries are
`{model, displayName, baseUrl, provider, apiKeyHelper, maxContextLimit?,
maxOutputTokens?}`
with the token fields omitted when the snapshot value is null. The verification
deliberately compares against a **snapshot read at update start**, not a re-read
of the target: omniroute-entry classification depends on `baseUrl`, so a
competing run with a different base would demote the just-removed entries to
"user entries" and false-positive the invariant (measured in the S19 storm:
re-read verification failed 18/18 runs with
`refusing to write ... user custom models changed` when two bases raced;
snapshot verification passes 18/18). Semantics match the other writers: last
writer per file wins, each fully verified against its own snapshot, and the next
non-concurrent run reconciles. When settings.json (or its `customModels` key) is
missing, a minimal `{"customModels": [...]}` file is created and droid adds its
own keys around it; static-thrifty is always kept (jcode's `$fixed` rule). droid
reads settings.json at model resolution time, so the API-key path
(`apiKeyHelper` → `~/.bin/scripts/omniroute-api-key`, which reads the sops env
file) needs no shell export and updates apply on the next model resolution
without a daemon restart.

## Proving the check can fail

Both variants live in scratch copies; the real script is never edited.

```sh
S=.agents/skills/verify-omniroute-combos
cp bin/scripts/omniroute-combos/omniroute-combos /tmp/variant

# Variant A: exact comparison instead of the band.
perl -0pi -e 's/else \(\$b > \$a \* 2\) or \(\$b \* 2 < \$a\)/else \$b != \$a/' /tmp/variant
bash $S/run-checks.sh --product /tmp/variant   # 34 mismatches, exit 1
#   band: exactly 2x is tolerated   expected keep, product rewrite

# Variant B: the id-set comparison removed (loses combo add/remove).
cp bin/scripts/omniroute-combos/omniroute-combos /tmp/variant
perl -0pi -e 's/\(\(\$prev \| keys\) != \(\$next \| map\(\.id\) \| sort\)\) or //' /tmp/variant
bash $S/run-checks.sh --product /tmp/variant   # 55 mismatches, exit 1
#   ids: combo added   expected rewrite, product keep
#   (re-measured 2026-11-06 at 516083b: 55. It was 54 when first recorded —
#   these counts drift whenever meaningful_change() evolves, e.g. the
#   $resized tracking added a case whose verdict now differs. Re-measure the
#   variant counts at every sync-commit bump, not just run-checks.sh itself.)

# e2e Variant C: revert the unique `.new.$$` intermediates (the 2026-11-06
# concurrency fix). Proves S19 has teeth.
cp bin/scripts/omniroute-combos/omniroute-combos /tmp/variant
perl -0pi -e 's/\.new\.\$\$/.new/g' /tmp/variant
bash $S/e2e.sh --product /tmp/variant          # FAILURES PRESENT at S19:
#   storm 4/18 succeed, 14 unexpected failures, swap-error detector fires
#   (measured 2026-11-06; the failure rate matches the 23/30 live measurement)

# e2e Variant D: hardcode a wrong context_window that the product's own
# self-verification cannot see (検算 2 compares against the same wrong list).
# Proves e2e.sh asserts content independently of the product.
cp bin/scripts/omniroute-combos/omniroute-combos /tmp/variant
perl -0pi -e 's/\{context_window: \.contextWindow\}/{context_window: 42}/' /tmp/variant
bash $S/e2e.sh --product /tmp/variant          # FAIL at S1 (coding:cheap ctx /
#   static-thrifty ctx), exit 1 — deterministic

# e2e Variant E: revert the fetch guard to the historical fail-open
# (`jq -e .` instead of the strict shape filter — the 2026-11-01 bug class).
# Proves S20 catches it. Measured 2026-11-06 at 516083b: FAILURES PRESENT via
# the data-not-array case — interestingly NOT as a bare jq error but through
# diagnosis drift: with the weakened guard, `{"data":{}}` passes (an object is
# truthy), `.data[]` iterates nothing, and the run dies at the combo-count
# check with `refusing to write empty lists` — the wrong message for this
# body, which the S20 assertion flags. html / concat / empty-data cases pass
# either way (parse errors and empty streams land in the same guards), so the
# data-not-array diagnostic is the load-bearing detector for this regression.
cp bin/scripts/omniroute-combos/omniroute-combos /tmp/variant
perl -0pi -e "s/jq -e 'type == \"object\" and \(.data \| type == \"array\"\)'/jq -e ./" /tmp/variant
bash $S/e2e.sh --product /tmp/variant          # FAILURES PRESENT at S20:
#   data-not-array: wrong diagnostic (empty-lists, expected body-shape)

# e2e Variant F: hardcode a wrong maxContextLimit in the droid entries (the
# 検算 2 compares against the same wrong list, so only the e2e's own jq
# assertions can catch it). Proves the factory assertions have teeth.
cp bin/scripts/omniroute-combos/omniroute-combos /tmp/variant
perl -0pi -e 's/\{ maxContextLimit: \.contextWindow \}/{ maxContextLimit: 42 }/' /tmp/variant
bash $S/e2e.sh --product /tmp/variant          # FAIL at S1 (coding:cheap / 
#   static-thrifty maxContextLimit), exit 1 — deterministic
```

`e2e.sh` accepts `--product PATH` exactly like `run-checks.sh`; variants C, D, E
and F were all measured on 2026-11-06 and the real script passes both harnesses.

Restore by deleting the scratch copy and running against the real script, which
passes. Removing `select($p != null)` was also tried and produced **0**
mismatches, which is the finding recorded above, not a gap in the check.

## Coverage record

- Files exercised: `bin/scripts/omniroute-combos/omniroute-combos` only, and
  only through the extracted `meaningful_change()` definition.
- Functions exercised: `meaningful_change()` and the inner `changed($a; $b)`
  (lines 196-229 as of the sync commit below). Everything else in the file is
  out of scope, as listed above.
- Helpers: `.agents/skills/verify-omniroute-combos/run-checks.sh` (driver and
  hand-pinned cases), `.agents/skills/verify-omniroute-combos/spec.jq`
  (independent specification).
- Sync commit: `5740206f029a49d74f720fe98170c7d67c1e1efd` (measured with e2e.sh
  125 PASS / ALL PASS and run-checks.sh 821 cases 0 mismatch)

The sync commit records the product revision this coverage was last confirmed
against. Move it forward **only after** re-running `run-checks.sh` against the
new revision and confirming the bounds above still describe the code. Re-measure
the mutation-variant counts in "Proving the check can fail" at the same time —
they are point-in-time observations and drift when `meaningful_change()` evolves
— caught 2026-11-06: variant B had rotted 54 -> 55. If `meaningful_change()`
grew a new argument, a new field, or a new branch, the domain must grow with it
before the commit is updated; if the function moved, `run-checks.sh` exits `2`
with a message instead of silently checking nothing.

## Tool versions

Verified with `jq-1.8.2`, `GNU bash 5.3.20` and GNU awk on NixOS. The check
needs only `bash`, `jq`, `awk` and `mktemp`; it exits `2` and names the missing
tool if any of them is absent. No network access, no `nix`, and no writes
outside the temporary directory.

## When to re-run what (2026-11-06 時点の完了状態)

検証面は 2026-11-06 に飽和した (5 ラウンド: 一次ソース検証 / 全コンシューマ実
読み取り / 並列ストーム S19 / e2e の mutant 証明 / 本 skill の variant 再測)。
以降の再実行トリガー:

- このスクリプトかコンシューマ (opencode plugin / dsh の !!js 式 / jcode ブロッ
  ク / vix 側) に変更が入ったら `run-checks.sh` + `e2e.sh` (20 シナリオ) を実行
  し、`--check` が exit 0 に戻ることを確認する。
- `meaningful_change()` を変えたら variant counts を含めて "Proving the check
  can fail" を再測る (54 → 55 の数字の腐りを R5 で補足済み)。
- upstream の combo 変化は timer が 30 分で収束させる。収束待ちは `--check`
  (exit 0 = 同期完了) を実行するだけでよい。
