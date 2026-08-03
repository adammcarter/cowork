# Completing the ADR 018 terminal states

**Date:** 2026-08-03
**Status:** proposed, under review
**Repo:** cowork-v2 (Swift 6.2, macOS 14, Swift Testing), worktree `cowork-v2-milestone-1-skeleton`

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

`dispatch` is a **synchronous** MCP handler (`Sources/cowork/main.swift`: `func dispatched(_:) -> CallTool.Result`).
It spawns the worker, blocks until it exits, settles the record, and returns. While it runs, the
stdio server can serve nothing else — so a `cancel(id)` call can never arrive.

ADR 018 clause 7 names three routes to `cancelled`:
a successful `cancel`, clean station shutdown, or detected station loss.

ADR 018 clause 9 closes the cheap-looking fourth:

> A client disconnecting **cancels nothing** — ADR 029 keeps its dispatch running.
> Losing the *station* is what ends live work.

So "owner loss" means *station* loss, not client disconnect. There is no shortcut: `cancelled`
requires that something can receive a call while a dispatch is live.

`DispatcherTests` already carries `returns while the work is still running` as an unimplemented
placeholder. Non-blocking dispatch was always the intended shape.

## Approaches considered

**A · Split the roles inside one process.** `dispatch` returns immediately; the work runs as a task;
an actor owns the records and orders claims. `cancel` and `status` become servable. This is the
ADR 029 clause 4/5 station-guardian seam with both roles as *objects* rather than processes.

**B · Build the station now (ADR 029 in full).** LaunchAgent, loopback MCP, credentials, project
contexts, the stdio bridge, guardian processes, journals, epochs, compatibility. Correct end state;
roughly ten times the work, most of it (auth, contexts, upgrade) unrelated to terminal states.

**C · Guardian processes without a station.** Gets ADR 022 clause 3's death pipe. But ADR 029
clause 5 says a guardian reports observations *up to a station* and never commits a record. With no
station there is nobody to report to — half a mechanism.

**Chosen: A.** It completes the terminal state set, which is the goal, and it draws the seam ADR 029
requires so that extracting the guardian to a process later is a move rather than a rewrite.
B is the next milestone. C cannot stand alone.

## Architecture

```
 MCP over stdio      all four handlers are `async` and RETURN PROMPTLY
 ┌──────────┬───────────┬────────────┬──────────────┐
 │ dispatch │  status   │   cancel   │     wait     │
 │  → id    │ → record  │  → claim   │ → id settles │
 └────┬─────┴─────┬─────┴─────┬──────┴──────┬───────┘
      ▼           ▼           ▼             ▼
 ╔═══════════════════════════════════════════════════════╗
 ║  actor Registry                    THE AUTHORITY      ║  029 cl.3
 ║  · owns the record store (the actor IS the lock)      ║
 ║  · claim(id, ending) → won | lost(ending that stood)  ║  018 cl.5
 ║  · holds, per live dispatch: its Task + its pgid      ║
 ║  · retains work that outlives the call that asked     ║
 ╚═══════════════▲═══════════════════════╤═══════════════╝
   observations  │                       │ cancel the Task
   flow UP       │                       ▼ (authority never flows down)
                 └──────┤ Guardian (unstructured Task, one per dispatch) │
                                      │
        ┌─────────────────────────────┼─────────────────────────┐
        │      withThrowingTaskGroup — first to finish wins       │
        │   exited()          deadline()          cancelled()     │
        │   DispatchSource    Task.sleep          isCancelled     │
        │   .processSource                                        │
        │        └────────► group.next() ◄──────────┘             │
        │                  group.cancelAll()                      │
        └────────────────────────┼────────────────────────────────┘
                                 ▼
                        ╭─────────────────╮
                        │  the worker      │  posix_spawn — UNCHANGED
                        │  its own pgroup  │  CLOEXEC_DEFAULT · SETPGROUP
                        │  ┌────────────┐  │  clean sigmask · SETSIGDEF
                        │  │ grandchild │  │  SIGTERM→grace→SIGKILL
                        │  └────────────┘  │  un-reaped zombie (pid reuse)
                        ╰─────────────────╯  F_SETNOSIGPIPE

  stdout/stderr ── DispatchSource.readSource  ──► Transcript  (no poll loops)
  stdin         ── DispatchSource.writeSource
```

### Two rules that make the seam real

From ADR 029 clause 5 — *observations flow up, authority does not flow down*:

1. **The guardian never commits.** It reports "the worker exited 3", not "this dispatch failed".
   Deciding what an observation means stays with the registry. This is what stops a cancel-induced
   exit being published as worker failure.
2. **The registry never blocks on a worker.** It orders claims and returns.

### No hand-rolled threads

The current `Spawner` blocks: `waitid(…WNOHANG)` + `usleep(20_000)`, `poll()` per pipe on a 50 ms
tick, and a `Thread` writing stdin. None of that blocking is inherent — every wait is kqueue-backed:

| today | becomes |
|---|---|
| `waitid` + `usleep` loop | `DispatchSource.makeProcessSource(identifier:eventMask: .exit)` |
| `poll()` per pipe | `DispatchSource.makeReadSource(fileDescriptor:)` |
| stdin `Thread` + `F_SETNOSIGPIPE` | `makeWriteSource` on a non-blocking fd |
| deadline compared inside the loop | `Task.sleep` racing the exit in a task group |

With those, nothing blocks a cooperative thread, there is no thread per dispatch, and no polling
latency. The guardian becomes an ordinary `async` function.

A dispatch outlives the MCP call that started it, so it cannot be a child task of the handler. It is
an **unstructured `Task` owned and retained by the registry actor** — the same ownership ADR 029
clause 3 gives the station.

## The cancel race

Swift task cancellation is *not* how a worker is stopped: `Task.cancel()` cannot interrupt a blocked
syscall, and nothing in Swift reaches into another process. `killpg` remains the means. Task
cancellation is how the *guardian* is told to stop waiting.

```
 cancel(id)                              guardian
    │                                       │
    │ 1. claim(.cancelled) ──► WON          │  ...still running
    │ 2. only now: killpg(SIGTERM→KILL) ───►│  worker dies
    │                        3. observes exit(9), reports it
    │                        4. claim(.failed) ──► LOST(cancelled)
    └──── the refusal IS the mechanism ─────────┘
```

ADR 018 clause 7 — "an exit caused by cowork's own cancellation cannot later be published as worker
failure" — then holds **by ordering, not by timing**. `DispatchRecordRefusal.alreadyTerminal`
already exists and already carries the ending that stood.

This is why the registry holds each live dispatch's **process group id**: it is the only worker state
the authority needs, and it lets `cancel` claim before it kills without asking the guardian.

### The other two races

- **Deadline vs completion.** ADR 019 clause 10 / ADR 018 clause 6: a worker that finished before the
  timer keeps its real outcome. Already correct — the task group's first result wins.
- **Declaration vs cancel.** ADR 026 clause 8: a declaration never overrides a claim already
  committed. Already correct — `Verdict.of` checks the deadline before the declaration, and the
  registry refuses a second claim.

## `wait` is in scope

Making `dispatch` non-blocking removes the only way a caller currently gets a result. ADR 019
clause 7 already specifies the replacement: `wait(id, timeout)` bounds how long the *call* blocks and
never cancels the dispatch. Without it every caller must poll `status`.

## What moves, and what does not

| Reshaped | Untouched |
|---|---|
| `Spawner` — wait/drain/stdin → Dispatch sources | `Verdict`, `DispatchState`/`canEnd` |
| `Dispatcher` — blocking → registry + guardian | `DispatchRecord`, `Transcript` |
| `main.swift` — sync → async, `+cancel` `+wait` | `WorkerDeclaration`, `DeclarationChannel` |
| `FileSystemDispatchRecords` — NSLock → actor-owned | `Configuration`, `Descriptor` |
| | `ChildEnvironment`, **the spawn setup** |

The spawn *setup* is explicitly kept. `CLOEXEC_DEFAULT`, the dedicated process group, the clean
signal mask, SIGTERM-then-grace, the un-reaped-zombie fix for pid reuse, and `F_SETNOSIGPIPE` were
each derived from a measured defect in the real product; three came from an independent review. None
relates to concurrency.

## Testing

~400 behavioural tests exist and are written against behaviour, not structure — "a worker does not
outlive the run that started it", "the child holds stdio and nothing else it was never given". They
must stay green **through** the change. Any that reddens indicates a decision changed while claiming
to change only the plumbing.

New coverage:

- `cancel` on a running dispatch ends it `cancelled`, and the worker's group is gone.
- `cancel` on a queued dispatch ends it `cancelled` (`canEnd` already permits queued → cancelled).
- `cancel` on a settled dispatch is refused by name and does not overwrite the ending that stood.
- A worker that exits *while* a cancel is in flight still ends `cancelled`, never `failed`.
- `dispatch` returns before the worker exits (the existing `returns while the work is still running`).
- `wait` returns when the dispatch settles; `wait` expiring returns live state and cancels nothing.
- Two concurrent dispatches: one cancelled, the other unaffected.

## Explicitly not claimed

- A dispatch does **not** survive its client's exit (ADR 029 clause 9).
- A `SIGKILL`ed cowork still orphans workers (ADR 022 clause 3 — needs a guardian *process* holding a
  death pipe).
- No launchd, loopback transport, credentials, project contexts, or stdio bridge.

These are the station milestone. The seam drawn here is what makes that milestone an extraction
rather than a rewrite.
