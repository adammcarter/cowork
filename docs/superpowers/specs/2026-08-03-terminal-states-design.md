# Completing the ADR 018 terminal states

**Date:** 2026-08-03, revised 2026-08-04 after adversarial review
**Status:** proposed
**Repo:** cowork-v2 (Swift 6.2, macOS 14, Swift Testing), worktree `cowork-v2-milestone-1-skeleton`
**Review:** `docs/superpowers/reviews/2026-08-04-terminal-states-adversarial.md` — nine findings,
five High. Every one is addressed below; the sections that exist *because* of a finding say so.

## The goal, stated narrowly

ADR 018 clause 1 defines six terminal states. Five are reachable today:

| State | Reached by | Status |
|---|---|---|
| `succeeded` | exit code 0 | ✅ |
| `failed` | non-zero exit, or a signal | ✅ |
| `timed_out` | the total ceiling (ADR 019 clause 4) | ✅ |
| `needs_input` | a worker declaration (ADR 026) | ✅ |
| `blocked` | a worker declaration (ADR 026) | ✅ |
| `cancelled` | — | ❌ **this work** |

Nothing else is in scope. This is not "build the station".

## Why `cancelled` is unreachable

`dispatch` is a **synchronous** MCP handler (`Sources/cowork/main.swift`). It spawns the worker,
blocks until it exits, settles the record, and returns. While it runs, the stdio server can serve
nothing else — so a `cancel(id)` call can never arrive.

ADR 018 clause 7 names three routes to `cancelled`: a successful `cancel`, clean station shutdown, or
detected station loss. Clause 9 closes the cheap-looking fourth:

> A client disconnecting **cancels nothing** — ADR 029 keeps its dispatch running.
> Losing the *station* is what ends live work.

So "owner loss" means *station* loss, not client disconnect. There is no shortcut.

`DispatcherTests` already carries `returns while the work is still running` as an unimplemented
placeholder. Non-blocking dispatch was always the intended shape.

## Approaches considered

**A · Split the roles inside one process.** An actor owns records and claims; a per-dispatch guardian
owns one worker. This is the ADR 029 clause 4/5 seam with both roles as *objects* rather than
processes.

**B · Build the station now (ADR 029 in full).** LaunchAgent, loopback MCP, credentials, project
contexts, stdio bridge, guardian processes, journals, epochs. Correct end state; roughly ten times
the work, most of it unrelated to terminal states.

**C · Guardian processes without a station.** ADR 029 clause 5 says a guardian reports observations
*up to a station* and never commits. With no station there is nobody to report to.

**Chosen: A**, with the protocols below. The reviewer confirmed the seam itself is sound — "one actor
should own lifecycle authority" — and that claim-before-kill is the correct ordering. What was
missing was every protocol *around* it.

## Architecture

```
 MCP over stdio      all handlers `async`, returning promptly
 ┌──────────┬───────────┬────────────┬──────────────┐
 │ dispatch │  status   │   cancel   │     wait     │
 └────┬─────┴─────┬─────┴─────┬──────┴──────┬───────┘
      ▼           ▼           ▼             ▼
 ╔═══════════════════════════════════════════════════════╗
 ║  actor Registry                    THE AUTHORITY      ║  029 cl.3
 ║  · the ONLY committer of records                      ║
 ║  · claim(id, ending) → won | lost(ending that stood)  ║  018 cl.5
 ║    ONE indivisible transaction — never suspends       ║  ← F3
 ║  · authorizeLaunch / registerSpawn handshake          ║  ← F2
 ║  · holds each live guardian, NOT a bare pgid          ║  ← F1
 ╚═══════════════▲═══════════════════════╤═══════════════╝
   observations  │                       │ terminate(generation)
   flow UP       │                       ▼ a COMMAND, not a signal
                 └──────┤ Guardian (unstructured Task, one per dispatch) │
                          owns pid · pgid · signalling · verification · reaping
                          exclusively, for the dispatch's whole life        ← F1
```

### Two rules, from ADR 029 clause 5

1. **The guardian never commits.** It reports "the worker exited 3", not "this dispatch failed".
2. **The registry never blocks on a worker**, and never signals one itself.

## The five protocols

These exist because the review showed the design was a shape without them.

### 1 · The launch handshake — closes finding 2

Without this, a cancel landing between `posix_spawn` returning and registration durably claims
`cancelled` with no group to signal, and the worker runs on behind a terminal record. For an
argv-delivery backend the task content is disclosed *by* spawning, so no later guard repairs it.

```
guardian                                     registry (actor)
   │  authorizeLaunch(id) ──────────────────► refuses permanently if
   │  ◄──── proceed | refused(ending)          already terminal
   │
   │  posix_spawn  (the ONLY window with no registered identity)
   │
   │  registerSpawn(id, pid, pgid) ─────────► installs identity
   │  ◄──── continue | terminateBecause(e)     under the actor's lock
   │
   └─ on terminateBecause: contain BEFORE any further I/O,
      before stdin delivery, before draining
```

A cancel arriving inside the spawn syscall loses no work: it is held at `registerSpawn`, which
returns `terminateBecause(.cancelled)`. A cancel arriving while `queued` makes `authorizeLaunch`
refuse permanently, so the spawn never happens — *Swift task cancellation is not relied on to prevent
a syscall*, which the original design correctly noted it cannot do.

### 2 · The claim is one indivisible transaction — closes finding 3

**"The actor is the lock" was wrong.** Swift actors are re-entrant at suspension points: if `claim`
reads a non-terminal record and then `await`s the staged write, rename and fsync, a second claim can
enter, read the same state, and *also* return `won`. Atomic rename makes each replacement atomic; it
is not a compare-and-swap.

So `claim` performs the durable write **synchronously inside the actor, with no suspension between
the check and the commit**, and returns `won` only after both the file and directory fsync have
succeeded. This is already how `FileSystemDispatchRecords.install` works — staged write, `fsync`,
`replaceItemAt`, `fsync` of the directory — and it is why keeping it non-`async` is a decision rather
than an oversight.

Consequences that must hold:

- A persistence failure returns a **fault** and the claim-dependent termination **does not run**.
  Killing a worker on a claim that was never durably recorded is the inverse lie.
- Output and containment settle **into the current generation**, never by replacing the record from a
  pre-cancel snapshot.

### 3 · The guardian owns kill and reap, exclusively — closes finding 1

The pid-reuse defence works only because one owner runs the whole sequence: observe without reaping →
kill the group while the zombie still reserves its number → reap. The first draft split that — the
registry held a bare pgid and killed "without asking the guardian" — which lets the guardian reap
first, free the identifier, and leave a later `killpg` to hit an unrelated group. That also
contradicts ADR 022 clause 8, which requires termination to be identity-checked.

So the registry holds **the guardian**, not a pgid, and cancellation is a *command*:

```
cancel(id) → registry.claim(.cancelled)   [durable, indivisible]
                     │ won
                     ▼
           guardian.terminate(generation)  ← the guardian kills, verifies,
                                             reaps, and acknowledges
```

The registry never calls `killpg` on a stored integer.

### 4 · The process source is a notification, not a wait protocol — closes finding 6

`makeProcessSource(.exit)` does not obtain status without reaping, does not distinguish a signal from
an exit code, does not keep the leader unreaped during group teardown, and does not report a
`waitpid` failure. It replaces *polling*, nothing else.

```
activate source ──┐
                  ├─► one exactly-once latch ─► status via waitid(WNOWAIT)
waitid(WNOHANG|WNOWAIT) once, right after activation ─┘   (no reaping yet)
                  ↑
     closes exit-before-activation, which the reviewer
     flagged as an unproven assumption rather than a
     confirmed platform behaviour
```

Reaping happens exactly once, after containment. Whether the exit-before-activation branch needs the
latch at all is settled by a **test on this machine**, not by reading the docs.

### 5 · Bounded source shutdown, and a transcript that is frozen before it is published — closes finding 5

A grandchild in another process group can hold the stdout write end open forever. Waiting for EOF
strands the dispatch; cancelling the source on process exit loses bytes already readable but
unhandled; settling while a handler still appends publishes a transcript that differs from the
durable one. The current code solves this and the first draft silently dropped it.

```
on leader termination:
   1. establish a cutoff
   2. bounded final drain on the guardian's serial queue (read to EAGAIN)
   3. cancel the source
   4. AWAIT the cancel handler — the barrier that makes the bytes ours
   5. close the descriptor
   6. freeze the transcript
   7. only then submit output settlement to the actor
```

Whether EOF was actually observed is **recorded**. If it was not, the stream is not called complete —
`Transcript` already carries that distinction.

## The cancel race, restated

Swift task cancellation is not how a worker is stopped: it cannot interrupt a blocked syscall and
nothing in Swift reaches into another process. `killpg` remains the means.

```
 cancel(id)                                  guardian
    │ 1. claim(.cancelled) [durable] ──► WON      │ running
    │ 2. guardian.terminate(gen) ────────────────►│ SIGTERM → grace → SIGKILL
    │                             3. observes exit(9), reports it
    │                             4. claim(.failed) ──► LOST(cancelled)
    └──── the refusal IS the mechanism ───────────┘
```

ADR 018 clause 7 then holds **by ordering**. `DispatchRecordRefusal.alreadyTerminal` already exists
and already carries the ending that stood.

### Deadline versus exit — closes finding 8

The first draft claimed the task group's first result wins, and that this preserved ADR 018 clause 6.
It does not: that **confuses scheduler delivery order with event order**. A delayed source callback
racing a waking `Task.sleep` says nothing about which happened first, so a worker that finished one
microsecond inside its ceiling could be reported `timed_out`.

The rule: **when the deadline path wakes, it checks child state before claiming.** If the child has
already exited, its real result is submitted instead. One absolute monotonic deadline is captured at
launch and used everywhere. Tested with deliberately blocked source and timer executors.

## Cancellation and containment are separate facts — closes finding 4

ADR 022 clause 7: process-group membership is *necessary but not sufficient*. A helper that escapes
to another group survives a group kill. ADR 018 clause 10 permits the terminal outcome to be
committed before containment settles — so `cancelled` is not itself a lie. The lie would be
presenting it as proof that work stopped.

Therefore: **cancellation settles containment as `unchecked`, never `clean`**, until ADR 022 clause
7's discovery (environment mark, identity ledger, group membership) exists. `status` already prints
`containment: unchecked`; `cancel` must not imply more. The test is a helper that escapes the group,
and the expected result for this milestone is `cancelled` **plus** honest `unchecked` — never an
unqualified "cancelled and gone".

## Shutdown, and an honest conformance statement — closes finding 7

An unstructured task retained by the actor outlives the *handler*, not the *process*. On clean client
EOF the stdio loop must not simply return:

```
1. stop accepting new dispatches
2. durably claim every live dispatch `cancelled`   (018 cl.7 — claim before signalling)
3. command each guardian to contain and drain      (022 cl.5)
4. await containment and persistence settlement
5. only then let main return
```

**Stated rather than discovered later:** ADR 022 clause 2 says a top-level dispatch is bounded by the
station rather than the client and keeps running when the host quits. This milestone has no station,
so it is **non-conformant with ADR 022 clause 2**, deliberately and temporarily. The `SIGKILL` hole
(ADR 022 clause 3) also remains. An ordinary disconnect must not silently use the `SIGKILL` failure
mode.

## Guardian failure is an observation — closes finding 9

Spawn setup and `posix_spawn` throw today, and the synchronous dispatcher catches them. An
unstructured task with no top-level catch would let the error escape: the record stays `queued` or
`running`, `wait` blocks forever, and `status` reports live work that never existed. ADR 018 clause 1
permits launch failure to end directly as `failed` from `queued`.

The whole guardian body is wrapped; every pre-spawn, spawn, source-setup, I/O, wait and reap failure
becomes an observation. A `defer` unregisters the guardian and closes each source exactly once. The
registry also monitors task completion, so a task that returns without settling cannot leave a live
record.

## `wait` is in scope

Making `dispatch` non-blocking removes the only way a caller currently gets a result. ADR 019 clause
7 specifies the replacement: `wait(id, timeout)` bounds how long the *call* blocks and never cancels
the dispatch.

## What moves, and what does not

| Reshaped | Untouched |
|---|---|
| `Spawner` — wait/drain/stdin → sources + the protocols above | `Verdict`, `DispatchState`/`canEnd` |
| `Dispatcher` — blocking → registry + guardian | `DispatchRecord`, `Transcript` |
| `main.swift` — sync → async, `+cancel` `+wait`, shutdown | `WorkerDeclaration`, `DeclarationChannel` |
| `FileSystemDispatchRecords` — stays synchronous, by design | `Configuration`, `Descriptor` |
| | `ChildEnvironment`, **the spawn setup** |

The spawn *setup* is kept: `CLOEXEC_DEFAULT`, the dedicated process group, the clean signal mask,
SIGTERM-then-grace, the un-reaped-zombie fix, `F_SETNOSIGPIPE`. Each came from a measured defect;
three from an independent review. None relates to concurrency.

## Testing

~410 behavioural tests exist and must stay green **through** the change. Any that reddens means a
decision changed while claiming to change only plumbing.

New coverage, one row per finding it defends:

| Test | Defends |
|---|---|
| cancel between spawn returning and registration → worker contained, not orphaned | F2 |
| cancel while `queued` → spawn never happens | F2 |
| two claims racing a slow fsync → exactly one `won` | F3 |
| fsync fails mid-claim → fault, and no kill runs | F3 |
| cancel after exit notification but before reap, with forced id reuse → no unrelated group signalled | F1 |
| exit before source creation / between creation and activation / after → correct status, one reap, no zombie | F6 |
| escaped grandchild holding stdout → settles promptly, tail kept, EOF recorded as not observed | F5 |
| worker exits one microsecond inside the ceiling, source callback delayed → `succeeded`, not `timed_out` | F8 |
| helper escapes the process group → `cancelled` **and** `containment: unchecked` | F4 |
| clean client EOF with a live dispatch → claimed and contained before exit | F7 |
| spawn of a nonexistent executable inside the guardian → `failed`, never a stranded record | F9 |
| cancel on a settled dispatch → refused by name, ending that stood is unchanged | 018 cl.5 |
| `dispatch` returns before the worker exits | the existing placeholder |
| `wait` returns on settle; expiry returns live state and cancels nothing | 019 cl.7 |

## Explicitly not claimed

- A dispatch does **not** survive its client's exit — non-conformant with ADR 022 clause 2 and
  ADR 029 clause 9, deliberately, until the station exists.
- A `SIGKILL`ed cowork still orphans workers (ADR 022 clause 3).
- Containment is never reported `clean`, because ADR 022 clause 7's discovery is not built.
- No launchd, loopback transport, credentials, project contexts, or stdio bridge.
