# The live session — `send`, and what it needs underneath

cowork-v2, branch `send`. ADR 016's `send`, and the three things that have to
exist before it means anything.

## The frame (mine, and why)

The command said `send`. **`send` alone is not a deliverable: there is nothing
to send to.** A dispatch cannot currently be interactive, and
`awaiting_input` — the state ADR 018 defines as "a live worker waiting for
`send`" — does not exist in `DispatchState`. So the slice is the whole
conversation:

```
  dispatch(interactive: true)  →  running
                                     ↓  the worker declares its turn done
                                awaiting_input      ← ALIVE, waiting for you
       send(id, "now do X")    →  running
                                     ↓
                                awaiting_input
       finish(id)              →  succeeded
```

**`output` stays out.** It is a read tool, independent of the conversation, and
belongs in its own slice.

**A turn ends when the WORKER SAYS SO**, through the declaration channel ADR
026 already gives every worker. The alternative — inferring it from a pause in
output — cannot tell a worker that is thinking from one that has finished, and
this codebase refuses to state what it has not established everywhere else. A
backend without the channel is refused by name, which ADR 016 clause 4 requires
of any unsupported operation anyway.

Both decisions are mine rather than the owner's: they follow from the repo's
own invariants, and neither is a product choice the owner was better placed to
make.

## What ADR 018 already fixes

```
  clause 1   queued → launching → running ↔ awaiting_input
             "`awaiting_input` exists only for a live interactive dispatch
              between completed turns, and is NOT terminal — it is a live
              worker waiting for `send`."

  clause 2   "A turn ending is not a dispatch ending. Only a SUCCESSFUL
              interactive turn moves to `awaiting_input`; a failed turn ends
              the dispatch `failed`. `send` returns an awaiting worker to
              `running`. `finish` from `awaiting_input` closes the worker and
              commits the successful last turn as the terminal outcome."

  clause 13  illegal transitions are refused AND RECORDED — `send` to a
             terminal dispatch, `finish` while a worker is actively running.
```

And the liveness distinction that names the whole feature: **`awaiting_input`
is a worker still running; `needs_input` is a worker that has gone.**

## Spike — run, and it found the constraint the design turns on

Today the guardian writes the task to stdin and **closes it, on every path,
deliberately**: *"a worker that reads its own stdin must reach EOF rather than
wait for a write that is not coming"* (`Guardian.swift:557-570`).

An interactive dispatch cannot do that — the pipe is how the next turn arrives.
So: what does holding it open cost?

```
  A · stdin HELD OPEN, three turns to a line-reading worker
        → 'turn: first', 'turn: second', 'turn: third', exit 0
        the conversation works, and needs nothing but the open pipe

  B · today's shape — one write, then close
        → 'turn: first', then 'saw EOF', and THE WORKER EXITED
        closing stdin is what ends a turn-taking worker

  C · a ONE-SHOT worker (reads all of stdin, then acts) with stdin held open
        → STILL WAITING after a second. It never sees EOF, so it never starts
        → closing stdin: replies immediately
```

**C is the finding.** Holding stdin open is not a free generalisation: it
BREAKS the existing one-shot contract. A `stdin_raw` worker that slurps its
task waits forever for an EOF that is no longer coming.

So stdin lifetime is **per dispatch, decided by the mode**, and it is not a
detail:

```
  ONE-SHOT     write the task · close · the EOF is part of the contract
  INTERACTIVE  write the turn · HOLD · close only when the session ends
```

That also means `finish` is not a nicety. **Closing stdin IS how an
interactive worker is told the conversation is over** (spike B), so a session
with no `finish` has no clean ending at all — only cancel or a deadline. Which
is the argument for the scope above, arrived at from the syscalls rather than
from taste.

## What I want attacked

1. **Is the mode the right axis for stdin lifetime**, or does something else
   already decide it — `task_delivery`, say, where `argv` delivery means stdin
   was never the channel and holding it open is meaningless?
2. **A turn's output.** Today the guardian collects output for the whole run
   and retains a tail. A conversation has turns; does each `send` return that
   turn's output, and if so where does one turn's output stop and the next
   begin, given the same pipe carries both?
3. **`awaiting_input` and the deadline.** ADR 019's execution bound is about a
   worker doing work. A worker waiting for a human is not working. Does the
   deadline pause, keep running, or is there a second, different bound?
4. **Ordering.** ADR 017 routes live side effects through the station. Two
   `send`s racing, or a `send` racing a `cancel` — the cancellation protocol
   already claims before it kills. What does `send` claim, and against what?
5. **The declaration channel already exists** and today ends a dispatch
   (`needs_input`, `blocked`). Now it must also end a TURN without ending the
   dispatch. Is that one channel with two meanings, or does a turn ending need
   its own verb — and what happens when a worker declares `needs_input`
   (terminal) during an interactive session?
