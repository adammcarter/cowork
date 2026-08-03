# Milestone 3 — the end states, one at a time

ADR 018 gives nine lifecycle states. Cowork-v2 has the vocabulary for seven and
can actually reach three.

```
NON-TERMINAL                     TERMINAL (six)
  queued          ✗ missing        succeeded    ✓ reachable
  running         ✓ reachable      failed       ✓ reachable
  awaiting_input  ✗ missing        cancelled    ○ named, unreachable
                                   timed_out    ○ named, unreachable
                                   needs_input  ○ named, unreachable
                                   blocked      ○ named, unreachable
```

The four `○` are unreachable for reasons, not by oversight — each needs a
mechanism that does not exist. This milestone builds those mechanisms, in the
order the dependencies allow.

---

## The loop

The same one milestone 1 used, which is in `implementation-loop.md`:

```
SCOPE → NAME → MIRROR → SORT → RED → GREEN → BITE → REVIEW → COMMIT → TRACK
```

**One change: the review is dogfooded.** Milestone 1 sent the REVIEW step to
Sirius through the cowork MCP server. That server is a different build; this
milestone sends it through **cowork-v2 itself**:

```
scripts/dispatch.py sirius <brief> --config .dogfood/config.toml
   → the built cowork binary, over real stdio
   → dispatch(task, backend: "sirius", workspace: null)
   → codex runs, blocking
   → status(id) → the review, read back out of the record
```

If cowork cannot carry its own review, it is not finished — and every rough
edge shows up here first, on us, on work we already understand. That is the
whole point of dogfooding rather than waiting for a user to find it.

---

## The scopes

| # | Scope | Reaches | Blocked by |
|---|---|---|---|
| E0 | Worker containment — no orphans, no stolen handles ☑ | — | — |
| E1 | The window before a worker exists ☑ | `queued` | — |
| E2 | A worker that never finishes ☑ | `timed_out` | — |
| E3 | A worker that says it stopped early ☑ | `needs_input`, `blocked` | — |
| E4 | Stopping one on purpose | `cancelled` | **asynchrony** — see below |
| E5 | A live worker between turns | `awaiting_input` | E4, interactive transport |

### E1 · The window before a worker exists — `queued`

**The hole.** `dispatch` writes the record and then spawns. In that window the
record says `running`, but no worker exists and no task content has been
disclosed. If cowork dies there, nothing can tell "never started" from "was
running when we lost it" — and those want opposite responses: one is safe to
retry, the other may have already done half the work.

ADR 018 clause 1 gives `queued` exactly this meaning, and says a launch failure
may end directly from it as `failed` — which is what the `cli.did-not-start`
path already does, from the wrong starting state.

Names: a record is born queued, not running · it becomes running only once the
task has been handed over · a worker that never started ends failed from queued
· `status` tells the two windows apart · the transition is one-way.

### E2 · A worker that never finishes — `timed_out`

A deadline, and the ending it produces. ADR 020's idle-versus-ceiling scar from
the legacy matters here: "it stopped talking after 45 minutes" and "it never
stopped" are different endings that call for opposite responses, and a caller
cannot pick one if both arrive as the same diagnostic.

Blocking dispatch makes this the scope that protects everything else — one
wedged worker currently hangs the call forever.

### E3 · A worker that says it stopped early — `needs_input`, `blocked`

ADR 026's declaration channel. These two states are reachable **only** by a
structured worker declaration; absent one, a clean finish stays `succeeded` and
a dirty one `failed`. That is why they are unreachable today and why they are
one scope: the same mechanism produces both.

This is also where `Verdict.Strength` finally earns `.declared` — every verdict
so far has been `exitCodeOnly`.

### E4 · Stopping one on purpose — `cancelled`

**Blocked, and worth stating why.** `cancel(id)` has to arrive while the
dispatch is live — but dispatch blocks the handler, and the stdio server serves
one caller. There is no moment at which a cancel could be received. This needs
the asynchrony deferred as `decisions-to-audit.md` #1, which needs something
that outlives the call.

### E5 · A live worker between turns — `awaiting_input`

The distinction ADR 018 draws sharply and cowork-v2 cannot express at all:
`awaiting_input` is a worker still running, `needs_input` is a worker that has
gone. Same words, opposite liveness — one means send it a message, the other
means start a new dispatch. Needs an interactive transport and E4's machinery.

---

## Rules

- One scope per pass. Tick it here and in the session task list together,
  immediately after the commit.
- ADR silent, wrong, or self-contradicting → decide, build, write it up in
  `decisions-to-audit.md`.
- A new collaborator or a reshaped type is a stop: write the question down.
- Verify with Xcode MCP only.
