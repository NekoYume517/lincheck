# Exit code contract

One table, because two of these codes are easy to conflate and doing so
produces a misleading report.

| Code | Meaning | A conclusion? |
|---|---|---|
| 0 | Linearizable | yes |
| 1 | Violation found | yes |
| 2 | Usage error | no — the command was wrong |
| 3 | Unknown (missing responses, invalid intervals, or search budget exhausted) | no |
| 4 | Input data error (unreadable/unparseable file) | no — there was nothing to judge |

A missing **required flag** is `2`, and the required set is per subcommand:
`check`/`minimize`/`visualize` need `--model` and `--history`; `gen`/`selfcheck`
need `--model`. Presence is judged by whether the flag actually appears on the
command line, never by the field's default value — otherwise omitting `--model`
would silently judge a `queue` history with `register` and report a confident
`1` plus a wrong diagnosis ("check your fixture's initial-state assumption")
for a history that is in fact linearizable. `--history` already failed loudly
this way (`缺少 --history` → `2`); this makes the two required flags agree.

Note: a history that *parses* but contains an invalid interval
(`start > end`) surfaces as `3` (Unknown), not `4` — the file was readable,
so `check` ran and reported "cannot judge" rather than "could not read".
`4` is reserved for failures before any history exists to examine.

A parsed `Nil` result means the response is unknown. Under the default
strict configuration, the checker reports how many responses are missing
and returns `3` before searching. `minimize` retains these operations for
inspection without claiming a violation, and `visualize` renders the timeline
with the same unknown verdict. Library callers can explicitly enable
`allow_unknown_results` to assume a model-compatible response for every `Nil`;
this still applies every recorded operation within its recorded interval and
does not implement optional completion of pending operations.

For example, `moon run cmd/lincheck -- check --history examples/unknown_results.jsonl --model register --json`
returns `{"verdict":"unknown","reason":"...2 个未知结果..."}` and exits `3`.
The same fixture works with `minimize` and `visualize` and also exits `3`.

## The distinction that matters

Codes 0 and 1 are **answers**. Codes 2, 3 and 4 are the **absence of an
answer**, for three different reasons.

The dangerous confusion is between `1` and `4`:

- `1` says "this history really is not linearizable". The system under test
  has a bug.
- `4` says "the history could not be read or parsed". Nothing was tested.

A script that maps both to "failed" will report a broken fixture file as a
discovered concurrency bug. That is the worst possible outcome, because it
sends someone debugging a system that was never examined.

## Why 3 is its own code

Linearizability checking has an exponential worst case. A sufficiently hard
history can exceed the search budget. At that point the honest answer is
"unknown", and it must not be rounded to either neighbour:

- rounding to `0` (linearizable) misses real violations
- rounding to `1` (violation) raises false alarms

Keeping a third state forces the caller to decide what to do with an
inconclusive run, which is the correct place for that decision.

## Telling a data error from a race *inside* code 1

`1` still means "this history really is not linearizable", but two very
different situations produce it, and conflating them sends someone debugging a
concurrency problem that does not exist:

- **concurrency race** — no total order explains the recorded results, yet
  every operation is individually plausible.
- **data inconsistency** — the counterexample is a *single* operation that
  contradicts the **initial state** (for example `Cas(1->2) -> Bool(true)` on
  a register initialised to `0`). No interleaving can explain it; the fixture
  or the initial-state assumption is what is wrong.

Both keep exit code `1`, because the file was readable and `check` did reach a
conclusion. The distinction is a **qualifier on a real conclusion**, so it must
not borrow `4` ("nothing was examined") or `3` ("cannot judge").

They are distinguishable in two places:

- `check --json` carries `"reason":"concurrency-race"` or
  `"reason":"data-inconsistency"` (library: `violation_reason`).
- The human-readable explanation prints `判定：这是数据不一致，不是并发竞态`
  for the second case, and lists the unplaceable operation for the first.

```powershell
# 数据自相矛盾：单操作，退出码仍是 1，但 reason 可编程区分
moon run cmd/lincheck -- check --json --history examples/cas_bad.jsonl --model register
# {"verdict":"non-linearizable","reason":"data-inconsistency","total":1,...}
```

## On `visualize` and `minimize`

Both subcommands run the checker as part of their work, and both inherit its
exit code. On a deliberately violating fixture such as
`examples/register_bad.jsonl` they therefore return `1`.

That is intentional, not a crash. It means these commands can be used in CI
directly, and it keeps the semantics consistent: every command that reads a
history reports what it found in the exit code.

When you only want the rendering, ignore the exit code. When you want a
verdict, use `check`.

### `--budget-ms` applies to all three commands

`check`, `minimize` and `visualize` all accept `--budget-ms`, and all three use
exactly the budget you pass — including every candidate check and re-confirmation
inside `minimize`. The budget applies **separately to each search/probe**; it is
not one shared wall-clock allowance for the whole minimize command.

That matters for the `1` / `3` split above. If a budget is too small for the
search, the honest answer is `3`; no command may substitute a longer default
budget. A run whose search was cut short is "no answer", not a violation.
`check` and `visualize` perform one search and therefore agree on the same input.
`minimize` may already have proved the original history violating and then hit
`Unknown` in a later probe; it must report `3` for the unfinished minimization,
not claim that no witness exists. Conversely, an already confirmed witness stays
confirmed if only a later deletion check is unknown, but its explanation must not
claim that every deletion was proved linearizable.

`--budget-ms 0` (or negative) means no time limit, as documented on
`CheckConfig`.

### The budget is a checkpoint, not a hard deadline

The budget is meant to be respected, but it cannot be enforced exactly: the
deadline is only *observed* at search-node boundaries, and one node (candidate
collection, model `apply`, cache-key construction) runs to completion. So a run
may overshoot by the time of the nodes between the expired deadline and the
next checkpoint — at worst one node in the dense phase, a few nodes in the
middle tier, and up to 255 nodes once the search is past 1024 nodes.

Two things this does *not* affect:

- the exit code — an overshooting run is still `3` unless the search actually
  finished, in which case its conclusion stands;
- the parse — reading and parsing the history happens **before** the search
  starts and is not charged to any budget. A 2.7 MB / 24000-operation history
  costs about 2 s to parse, which dominates wall-clock time for small budgets
  (`--budget-ms 1` finishes in ~2 s end to end even though the search itself
  stops after 1 ms and one node).

Measured on a 24000-operation history (search segment only, `register`):
`--budget-ms 1` → 1 ms / 2 nodes, `--budget-ms 10` → 10 ms / 20 nodes,
`--budget-ms 50` → 51 ms / 96 nodes.


## `selfcheck`

`selfcheck` is a meta-test, but it reports through the same table:

| Code | Meaning |
|---|---|
| `0` | every seed produced a conclusion: legal histories accepted, injected violations caught, and every seed actually carried an injection |
| `1` | the checker itself is wrong: a legal history was judged violating, an injected violation was missed, or the injection stage did not run for every seed |
| `2` | usage error (unknown model, negative counts, `processes × ops` out of range) |
| `3` | at least one seed's search exceeded its budget, so the self-check reached no conclusion |

`3` matters here for the same reason it does everywhere else: a slow machine must
not be reported as a broken checker. With the default 5000 ms per-seed budget a
`3` means "no answer this time" (fewer `--ops`, or a quieter machine), while a
`1` means "look at the checker".