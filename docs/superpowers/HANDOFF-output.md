# Output retention — overnight handoff

**Where it stopped: station 8, waiting for you.** Everything through station 7 is
done and verified. Nothing is pushed, nothing is merged.

```
  ✓ 0 worktree   ✓ 3 spike    ✓ 6 green
  ✓ 1 rules      ✓ 4 spec     ✓ 7 verify
  ✓ 2 frame      ✓ 5 red      ⏸ 8 SIGN-OFF ← you
                                9 land
```

## Read this first

**Xcode MCP disconnected at 02:28 and never came back.** Everything since ran on
`swift build` / `swift test` with the backslash override. That is a deliberate,
announced fallback, not a silent substitution — run `/mcp` to restore it.

## What it does now

A worker emits bytes. Cowork keeps a bounded raw-byte tail in memory while it
runs, seals ONE immutable generation once the worker is terminal and capture has
settled, and `output` pages over that generation by source.

Verified on the built binary, not just in tests:

```
  state: available          end: eof          suffix: complete
  bytes-read: 11            bytes-retained: 11
  content-encoding: base64  content: AQL//kFCQwBYWVo=

  decodes to  b'\x01\x02\xff\xfeABC\x00XYZ'      BYTE-FOR-BYTE MATCH
```

Invalid UTF-8, a NUL, and text all intact — the property `Transcript` could
never have had, because it stores a `String` and would have replaced those bytes
irreversibly.

## Numbers, all measured by me

- **800 tests, 14 failures, and all 14 are the `unimplemented()` placeholders by
  name** (11 `DispatcherTests`, 2 `GuardianRunTests`, 1 `VerdictTests`).
- The journey bundle passes **392 of 392**.
- `uc verify`: **99 rows pass**, twelve of the thirteen for this slice among them.
- Canary absent, no leaked workers, tree clean, 20 commits.

## A real bug, found and closed

A worker could write a valid declaration sealed with its own token and an 18 MB
`reason`. It reached `record.json` verbatim, pushed the record past the 16 MiB
projection limit, and `list` answered:

```
error: unreadable
detail: the record is 18095761 bytes, over the 16777216-byte limit a projection
        will read; nothing cowork writes is that large
```

Cowork wrote that file, so the last clause was false — in the one system whose
whole discipline is not claiming what it has not established. Two defects: a
worker could make its own dispatch permanently unlistable, and the message sent
whoever read it hunting for corruption that was not there.

Closed. Same probe now: **record 577 bytes, dispatch lists normally.** A
symlinked `COWORK_DECLARE_PATH` is refused by name rather than followed.

## Four things I want you to weigh, not four things I hid

1. **`wait`'s progress heartbeat is not built.** This was your steer — the live
   tail belongs on `wait`, not on `output` — and it is designed (v6) and proven
   feasible on the SDK, but no red test covers it and nothing emits one. Its
   use-case row is deliberately still `planned`. **So today you still cannot
   watch a running worker.**
2. **Purge and the global `sealed_bytes_total` ceiling are validated and
   reported but not enforced.** Nothing collects sealed generations yet.
3. **A crash mid-seal leaves an orphan temp file.** The record correctly settles
   `unavailable(owner_lost_before_seal)` — honest — but nothing sweeps the
   orphan.
4. **No redaction engine.** The cursor binds dispatch, generation, source and
   position; there is no redaction-policy digest in it because there is no
   policy.

## What the design gave up, and why

Four rounds of review produced continuity barriers, three-axis states, quota
ledgers and purge transactions — each fix justified, the sum unbuildable. Round
4 answered **SIMPLIFY BEFORE BUILD**, and the live half was cut wholesale: no
live follow, no moving cursors, no `since_sequence`, no turn filtering.

Turn filtering hurt most, and cutting it was right: the stamp recorded the turn
cowork was on when it *read* the bytes, which is a function of buffering and
scheduling rather than a causal boundary. A feature called "per-turn output"
that attributes by read time breaks the rule this system exists to keep.

`contains` stays refused permanently: it is a binary-search oracle over redacted
bytes — ask whether output contains `sk-a`, then `sk-ab`, and recover a secret a
character at a time.

## Also fixed on the way

**A harness defect that was hiding every journey test.** One journey whose cowork
refuses its configuration was *killing* the whole bundle — not failing it. Three
consecutive runs reported "408 tests in 42 suites" while running zero journey
suites. Two layers: SIGPIPE, and then an uncaught Objective-C exception from
`FileHandle.write` on EPIPE once SIGPIPE was ignored. Both fixed.

It is pre-existing fragility in shipped test infrastructure, and it stayed
invisible because Xcode masks both layers and `swift test` masks neither. Losing
the MCP runner is the only reason it surfaced at all.

## Next step

Station 8 is yours. If you want the demo staged and rehearsed before you look,
say so and I will run demo-prep first, as the loop asks.
