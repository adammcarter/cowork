# Completing the terminal states — `cancelled` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `cancelled` — the sixth and last ADR 018 terminal state — reachable and correct.

**Architecture:** A durable store serialised **across processes** by a per-dispatch advisory lock, whose commitment is attested by an external marker rather than by the record itself; a process-lifetime ownership lease so every record has exactly one authority; an `actor Registry` as that authority; an `actor Guardian` per dispatch owning process identity through a phase machine. Every terminal ending claims durably before anything is signalled. The replacement is built unconstructed, tested against temporary roots, and activated by changing one composition point.

**Tech Stack:** Swift 6.2 (strict concurrency), macOS 14, Swift Testing, `modelcontextprotocol/swift-sdk` 0.12.1, Dispatch, Darwin.

<!-- agent-setup:writing-plans-plan:v1 -->

**Execution default: superpowers:subagent-driven-development.**

---

## SHIPPED — read `docs/superpowers/HANDOFF-2026-08-04-cancelled.md` first

All five milestones landed on 2026-08-04. **483 tests, 468 passing, 15 failing**
(the `unimplemented()` placeholders, unchanged throughout).

| | Commit | |
|---|---|---|
| M1 | `0f77f61`, `8eba1d3` | store: cross-process lock, commitment marker, evidence settlement |
| M2 | `2b99446` | `ProcessControl` / `ProcessEventSource` seams |
| M3 | `6de8b60` | ownership lease |
| M4 | `810332f`, `afa7898`, `035e9a1`, `401c641` | registry, guardian, `launching`, the one cancel/timeout/shutdown protocol |
| M5 | `54e9fca` | activation — one composition-point switch |

**Two defects were found after M5 that the plan did not anticipate, and neither
reddened a test.** Worker declarations went dark (`880f30d`) and the launch
window orphaned workers (`7e899c8`). Both are written up in the handoff. The
plan's decomposition was sound; what it did not carry was a rule that every
milestone must be proven by something that runs a real worker end to end. Add
that before writing the next one.

The handoff also names what is knowingly **not** done — the deadline-supervision
task leak, `containment` never being `clean`, no `journey` verifier harness, and
ADR 022 clause 2 non-conformance.

---

## Review history — five rounds, and what each cost

| | Shape | Result |
|---|---|---|
| v1 | 8 milestones | 15 findings, 10 High |
| v2 | 9 milestones | 12 findings, 9 High |
| v3 | 4 milestones, "it's atomic" | 9 findings, 8 High |
| v4 | 5 milestones, dark then activate | 7 findings — **no-build**, one named blocker |
| **v5** | **this** | budget spent; build |

Round 5's verdict was *"no-build as specified"* with a single first change, which is the most useful
answer a review can give. It is applied below, along with the other six.

## The blocker, and its fix

**A record cannot attest to the durability of its own installation.** v4 said `Stored` would carry a
`persistence` field so any reader could tell `committed` from `installedButNotFlushed`. The bytes are
chosen *before* the result exists: the store encodes, flushes the staged file, renames, and only then
discovers whether the directory flush worked. Encoding `committed` lies when the flush fails; encoding
`uncertain` lies when it succeeds; rewriting afterwards raises the same question about *that* write.

**An external, pessimistic marker instead:**

```
1. install the record, carrying persistence: uncertain
2. fsync the record file, then the dispatch directory
3. ONLY THEN write a generation-specific marker  <root>/.committed/<id>.<generation>
4. fsync the marker and its directory
5. a reader treats a matching marker as committed; no marker means uncertain
```

Failing to write the marker yields **false uncertainty, never a false claim of commitment.** That
asymmetry is the whole design: cowork may understate what it knows, never overstate it.

---

- [ ] **Milestone 1: One writer at a time, and commitment it can prove**

**Closes:** r5 F1, F2, F5, F7 · r4 F1, F6, F7 · r3 F2, F3, F11, F12 · r2 F2, F3, F15.

**Delivered:** cross-process exclusion; the marker protocol; a transaction whose result is the
linearization point; generation; evidence settlement with its own state machine; versioned schema and
migration; and a compatibility adapter with per-operation uncertainty policy.

**Demo:** two real cowork processes, held at IPC barriers, both reaching the point where they would
read the same generation. Exactly one wins. The same test against a deliberately unlocked double
shows **both** winning — which is what the build does today.

### The lock contract, specified rather than named

Round 5: "`flock`/`F_SETLKW`" is not a specification, and the two are not interchangeable — POSIX
record locks are *process*-associated, so two store instances inside one process would not exclude
each other.

- a **process-global keyed mutex** per canonical `(root, dispatchID)`, covering the in-process case;
- **one** advisory-lock API, used by every writer, covering the cross-process case;
- the lock lives on a **permanent separate `record.lock` inode** — never `record.json`, because
  `replaceItemAt` changes that path's inode while a descriptor stays attached to the old one;
- `open(O_CREAT | O_RDWR | O_CLOEXEC, 0o600)`, never truncated, unlinked or collected while the
  dispatch directory exists;
- fail **closed** on any lock error; retry `EINTR`;
- `O_CLOEXEC` so no worker inherits a lock or lease descriptor.

A `status` read does **not** take the lock — atomic replacement gives it a whole record either way.
Recovery re-reads under the lock before writing; a status snapshot is never authority.

### Settlement is its own state machine

Round 5 F4: v4 made `wait` resume on settlement without defining settlement *failure*, so a terminal
record whose `settleEvidence` returned `.notCommitted` strands every waiter forever.

```swift
enum Settlement: String, Codable, Sendable {
    case pending, complete, persistenceUncertain, persistenceFault
}
```

`persistenceUncertain` resumes `wait` with the uncertainty exposed. `.notCommitted` after bounded
retries resumes `wait` with `persistenceFault` — never a hang.

### Per-operation uncertainty policy

| Operation | On an uncertain install |
|---|---|
| `write` | retry the flush; if still uncertain, return the id **with** an uncertain result — never a plain refusal for a dispatch now visible on disk |
| `start` / `launching` | **do not spawn.** No task has been delivered yet; retry or durably restore the prior state |
| terminal `settle` | proceed and command termination — the ending is visible and must be true |
| `settleEvidence` | bounded retries, then `persistenceFault`, which still resumes waiters |

### Migration, and the mixed-version hazard

`Stored` gains `version`, `generation`, `containment`, `sawEOF`, `settlement`. Synthesised `Codable`
with new non-optional fields makes every existing record fail to decode — so a versioned decoder, with
absent EOF decoding to **`unknown`** rather than `false`.

Round 5 F2: **a process already running the old build does not start cooperating because the binary on
disk changed.** So this is a quiescent upgrade — old servers stop before M1-backed processes serve
mutations, and ownerless legacy non-terminal records are not auto-reconciled while legacy servers may
still be alive. **Test with the current binary as process A and the M1 binary as process B.**

### Discriminating tests

Two OS processes at IPC barriers, asserting exclusion **positively** — round 5 F7 showed that merely
starting two claimants passes with no lock at all, because the scheduler may simply let one finish
first. Plus: two store instances in one process · stale generation refused with bytes unchanged · the
verdict's state, diagnostics *and* strength unchanged by evidence · `sawEOF` round-trips
true/false/unknown · every durability test **reopens the store** · fault injection at every write,
rename, dir-fsync **and marker** boundary · a real fixture written by the current build · the marker
protocol proven in both directions (marker present after success, absent after injected failure, and
never present when the flush failed).

---

- [ ] **Milestone 2: The seams**

`ProcessControl` (spawn · status-without-reaping · signal · verify · reap) and `ProcessEventSource`
(exit and read delivery), with recording fakes. **Contract tests only** — there is no Guardian yet, so
any defence test here could only assert a negative and would pass against an implementation that never
signals at all.

---

- [ ] **Milestone 3: A record has exactly one owner**

**Closes:** r4 F2, F8 · r5 F3.

A process-lifetime ownership lease: a unique epoch file with an exclusive advisory lock, acquired
before any live record is written and held until exit; the epoch on every live record;
`ownedElsewhere` refusals; owner loss ending **`cancelled`** with owner-loss provenance,
`containment: unchecked`, `sawEOF: unknown` — never `failed`, which would report a worker outcome
nobody observed.

**The recovery sequence, exactly** (round 5 F3 — and the lock order is not optional):

```
1. attempt the foreign epoch lease NON-BLOCKINGLY
2. if it fails            → ownedElsewhere, touch nothing
3. if it succeeds         → HOLD it through all reconciliation
                            (acquisition IS the liveness proof, not a probe)
4. acquire the per-dispatch lock          ← lease → dispatch, NEVER the reverse
5. re-read and verify owner epoch, generation and state inside the transaction
6. commit from that current record
7. release the dispatch lock, then eventually the lease
```

Reversing steps 3 and 4 deadlocks: B holds the dispatch lock waiting for A's lease while A holds the
lease waiting for the dispatch lock.

**Recovery is retried on `status`, `wait` and mutation, plus a bounded periodic sweep.** Startup-only
probing leaves a record `running` forever if its owner dies a moment after the scan. The sweep also
covers **terminal-but-unsettled** records, settling `containment: unchecked` and `sawEOF: unknown`
without touching the verdict.

Tools are not served until reconciliation completes.

---

- [ ] **Milestone 4: The replacement, built unconstructed**

`actor Registry`, `actor Guardian`, `launching`, the launch handshake, `LiveSlot`, `wait`, two-phase
shutdown, cancel **and timeout** — implemented, and fully raced against the M2 fakes.

**"Dark" means unconstructed, not merely unrouted** (round 5 F6). A lease and a reconciliation sweep
are side effects of *construction*. So the dark graph is **never instantiated from the production
composition root** — only from tests, against temporary roots. The public façade and handler adapters
are built dark too, so M5 changes one dependency-selection point and nothing else.

**Pre-activation proof:** starting the M4 executable creates no second lease, performs no
reconciliation, and makes no process-control call.

Race tests: forced pid reuse with the full positive sequence · `terminate()` suspended in grace while
`run()` resumes → exactly one reap, no signal after · two claims at one barrier → one `won` ·
dir-fsync failure → termination runs and a **foreign reader** sees the uncertainty · cancel between
spawn and registration → contained before further I/O · cancel before `authorizeLaunch` commits → no
spawn (the honest contract; the "spawn never happens after `launching`" claim is **gone**) · admission
racing shutdown · worker exiting either side of its ceiling with the notice withheld · grandchild
holding stdout · descriptor reuse · handler cancelled between commit and command · terminal record
whose settlement fails → `wait` returns with `persistenceFault`.

---

- [ ] **Milestone 5: Activation**

One commit, changing one composition point: routing switched to the registry, `Spawner` and
`ProcessSpawner` deleted, `+cancel` `+wait` served, shutdown barrier wired. **No new logic** —
everything switched on was proven in M4.

**Demo:** through the built binary — dispatch a 60-second worker, `cancel` it, `status` shows
`cancelled` with `containment: unchecked`, `pgrep` finds no survivor, the partial transcript is there.

---

## Before M4 begins

- **Amend ADR 018** — `launching`, the ownership lease and epoch, owner loss ending `cancelled`,
  persistence uncertainty and settlement state.
- **Update the design document** to carry the cross-process lock, the marker protocol and the
  store-transaction linearization point.

## Known risks, carried deliberately

- The lock reasoning assumes a **local** filesystem with ordinary macOS advisory-lock and `fsync`
  behaviour. A record root on a network mount needs its own test or an explicit refusal. Not built.
- Knowingly **non-conformant with ADR 022 clause 2** — a dispatch does not survive client exit.
- Containment is never `clean`; `pending` until the guardian acknowledges, then `unchecked`.

## Global Constraints

- **Verify with Xcode MCP only.** ~410 existing tests green at every commit; a reddening test means a
  decision changed by accident — stop, do not adjust the test.
- **Every new test must DISCRIMINATE**: name the plausible wrong version that would still pass and
  close that hole. Cross-process tests use two real OS processes **at barriers**, not two tasks.
- Never test file contents. Suite names equal file names; test names short and verb-first.
- Payloads conspicuous, never destructive; injection-shaped strings name `/tmp/cowork-must-not-exist`.
- Commits allowed, **no pushes**. Do not rebuild `.dogfood/cowork-pinned`.
