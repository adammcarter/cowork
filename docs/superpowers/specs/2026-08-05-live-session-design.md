# The live session — `reply`, and what it needs underneath

cowork-v2, branch `live-session`. ADR 016's messaging tool — named `reply`
since ADR 031 — and the three things that have to exist before it means
anything.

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
       reply(id, "now do X")   →  running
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

## v2 — after round 1 (no-build): an open pipe is not a protocol

My spike proved the pipe SURVIVES. It proved nothing about where one message
ends and the next begins — and a line-reading worker is not a general contract.
Embedded newlines, two sends arriving back to back, a partial write, a message
larger than the pipe buffer: every one of them is ambiguous on a bare pipe.

**So the first change is a versioned interactive turn protocol**, not a held
descriptor:

```
  FRAMING      explicit message boundaries — never "a line"
  turn-id      durable, and carried by every part of the exchange
  turn_complete(turn-id, outcome)   a TYPED declaration, its own verb
  DELIVERY     bounded, cancellable, with defined acknowledgement
```

**Mode is the wrong axis and I had it wrong.** Mode selects the conversational
LIFECYCLE. What stdin does is decided by transport, task delivery, session
framing and the close protocol — an endpoint session has no stdin at all, and
an argv-delivered first task may still use stdin for later turns.

```
  WRONG (v1)   one-shot → close        interactive → hold
  RIGHT        transport + delivery + framing decide the descriptor;
               mode decides the conversation
```

**`send` must not return the turn's output.** stdout, stderr and the
declaration channel are separate descriptors; the order they become readable
cannot establish where a turn's output stopped. `send` returns an
acknowledgement, the current state, and the `turn-id`. Reading output stays
`output`'s job — which is also why it was right to keep it out of this slice.

**Three deadlines, because there are three risks:**

```
  per-turn      runs during delivery and execution
  input-wait    runs in awaiting_input — a human is slow, not a hang
  total         absolute, runs throughout
```

One timer paused and resumed cannot express all three.

**`send` claims durably BEFORE it delivers.** `awaiting_input → running` has no
truthful state for "accepted, partly written" — so a `delivering_input` state
(or an orthogonal pending-turn record) exists for exactly that moment. And the
pipe write must NOT happen on the station actor: a worker that stops reading
would block the ordering point and prevent `cancel` from ever entering it.

**One channel, a new verb.** `turn_complete` is distinct and correlated to the
current turn. `needs_input` and `blocked` stay terminal during an interactive
session and never become aliases for `awaiting_input` — the live-versus-ended
distinction is the whole point of the state.

## The names change: `reply` and `resume`

The owner's call, and the reason is that `send` and `follow_up` do not tell you
which one keeps the agent alive:

```
  send      →  reply     you reply to something WAITING for you
  follow_up →  resume    you resume something that STOPPED

  the family:  dispatch · reply · finish · resume
               cancel · wait · status · list · output · capabilities
```

The distinction the pair has to carry is ALIVE versus GONE, and ordinary
English carries it: you reply to someone present, you resume something halted.
Neither needs a paragraph of documentation to disambiguate.

**This is blocked on ADR work, and the block is real.** ADR 016 clause 11:
breaking a core tool NAME requires a superseding ADR and a protocol-version
change. That is the exact clause that returned three no-builds on the `list`
slice, and it does not care that the new name is better. ADR authorship is
owner-invoked, so this design records the decision and does not act on it.

Until that ADR exists there are two honest routes and no third:

```
  A · build as `send`, rename when the ADR lands
      the contract stays whole; one mechanical rename later

  B · build as `reply` and hold the branch unmerged until the ADR exists
      no interim contradiction ever ships
```

Neither is mine to pick.

## v3 — after round 2: reviewed session DRIVERS, owned by code

The framing question resolves the way the verdict rules already did.

```
  ✘ the row DECLARES its framing      config that can define a protocol
                                      can define success, and can lie
  ✔ the row SELECTS a reviewed DRIVER exactly ADR 007 clause 5's shape
  ~ only cowork-protocol workers      too narrow, and unnecessary
```

**A driver is one reviewed unit and owns the whole conversation**, not a
delimiter: initial-task delivery, reply framing, the turn-result declaration,
close semantics, bounds, and transport. Configuration selects an identifier and
authors nothing.

**A vendor CLI is interactive only when its EXISTING behaviour matches a
reviewed driver, or a reviewed adapter implements that contract.** Otherwise it
stays one-shot and `dispatch(interactive: true)` is refused by name — the
refusal ADR 016 clause 4 already requires.

**The driver's versioned fingerprint is frozen INTO the dispatch**, so a
configuration reload cannot change a live session's protocol underneath it.
The same discipline as the config snapshot, one layer down.

**The turn declaration is neutral about who decides:**

```
  turn_result(turn-id, outcome: succeeded | failed)

  succeeded → awaiting_input        the worker reports; the STATION claims
  failed    → terminal failed
```

One verb, because the worker is reporting an outcome rather than choosing a
destination — the station remains the claimant, so this stays one claimant
among cancellation, timeout and owner loss under ADR 018 clause 8.
`needs_input` and `blocked` stay terminal inside an interactive session.

**Input-wait expiry is `timed_out`, with `input_wait` provenance, mandatory.**
The word is right — a bound was set and exceeded — and the provenance is what
stops it claiming the worker was computing. Same discipline as a verdict
carrying its strength.

**The durable claim stays, and may be cheaper than a record rewrite.** A
compact turn journal is enough; the durability BARRIER is not. And the turn-id
must survive a restart even though the worker cannot — not to resume it, but as
recovery evidence and to reject a stale event from a turn that is over.

### What this collides with in shipped code — all of it real

```
  capabilities   `interactive` and `resume` provenance must come from the
                 FROZEN DESCRIPTOR, not the constants I removed in the
                 naming audit. The fields return when the driver exists.

  list           its CLOSED state vocabulary must gain awaiting_input and
                 any pending-delivery state — and the filter refuses a
                 state outside that vocabulary, so this is not optional.

  bounds         framed-size limits apply AFTER session encoding, not
                 before. Encoding inflates, exactly as escaping did.

  escaping       a raw reply must NOT pass through the display renderer.
                 Only diagnostics and rendered copies do. Escaping a
                 message on its way to a worker would corrupt it.

  launch guard   any adapter executable is a process image, so the
                 absolute-path guard applies to it too.
```

## The one contract decision left open

**What does `reply` acknowledge?**

```
  A · durable admission into a cancellable writer
        fast · a caller learns the turn was accepted, not that it landed
  B · complete pipe delivery AND a durable running state
        slow · a caller learns the worker actually has the message
```

They are different promises and cannot share one vague "acknowledged".

## v4 — after round 3: a reply names the turn it answers

**The signature changes, and I had missed the reason entirely:**

```
  reply(id, expected-turn-id, message)
  finish(id, expected-turn-id)
```

State gating is not enough. A delayed `reply` can arrive after ANOTHER caller
has completed a whole turn and the session has returned to `awaiting_input` —
the state check passes, and the message lands in the wrong conversational
context. A delayed `finish` closes a later turn than the caller ever saw.

```
  caller A                     session                    caller B
  ────────                     ───────                    ────────
  observes turn 4              awaiting_input(4)
  … slow …                                                reply → turn 5
                               running
                               awaiting_input(6)
  reply "…"        ─────────▶  state says OK ✓
                               and it answers a conversation
                               that moved on twice
```

**Exactly one operation claims a given awaited turn.** A stale request is
refused before persistence and before delivery — not after, because a claim
that has already been written down is a turn somebody has to unwind.

**The acknowledgement is A, and it says what it is** rather than being called
acknowledged:

```
  reply-admission: committed
  in-response-to-turn: 4
  turn-id: 5
  input-transfer: pending
```

Completing the pipe write would still not prove the worker read or parsed
anything — it proves bytes reached a buffer — while making `reply` block on a
worker that stopped reading, which is the failure we moved off the station
actor to avoid. B buys a stronger-sounding word for identical uncertainty.

**A later failure has no second response.** An EPIPE, a partial write, a
delivery deadline: all arrive after `reply` returned, so they surface where
every other asynchronous truth does — the durable record, `status`, `wait`.
There is no callback and no amended reply.

**A second reply is REFUSED, never queued**, while delivery or execution is
active. Queuing would make cowork the owner of an ordering nobody asked it to
keep.

**The driver is visible where it helps and nowhere else:** the configured
driver id and version in `capabilities`, the FROZEN driver and its
compatibility fingerprint in `status`. Not in `list` — a row is a summary and
this is a detail about one dispatch.

**`interactive` and `resume` stay separate capability facts.** One never
implies the other: a worker can hold a conversation and be unable to resume a
finished one, or the reverse.

**And the driver stays protocol-centric and code-owned.** No delimiters, no
completion regexes, no shell fragments, no parser templates, no success
strings may enter through configuration — the escape hatch this abstraction
would become if any of them did.

## Still open for round 4

**What terminal state does a standalone input-control fault map to?** A
delivery that fails on its own — not a worker that exited, not a deadline —
has no obvious existing home. `failed` says the work failed; the work never
got the message.

## v5 — after round 4: the delivery fault splits by CAUSE

My blanket `cancelled` was close and wrong on one arm. A deadline is not the
same fact as a broken pipe, and one word for both would have buried the
difference at exactly the moment somebody needs it.

```
  delivery DEADLINE expired      →  timed_out
                                    provenance: input_delivery
                                    a bound was set and exceeded — the
                                    word it has always meant

  EPIPE · partial write ·        →  cancelled
  lost channel · writer fault       provenance: input_delivery_fault
                                    the station claims, THEN contains.
                                    cowork's own ending, not the worker's

  worker ending already won      →  keep the worker-derived outcome
  caller cancel · owner loss     →  keep their existing provenance
```

**The still-live worker is killed through the ordinary containment path**
after a non-timeout fault — and what it already said is kept. Previously
captured output and the last successful turn stay retained; the terminal
cancellation does not reach back and rewrite them as worker failure. The
conversation really did happen up to the point the channel broke.

**The journal records BOTH admission and transfer settlement:**

```
  input-transfer:  pending  →  complete | fault | uncertain
```

The second durable write is unavoidable — but it rides along with the durable
transition to `running`, or with the terminal claim, rather than becoming a
third write of its own. The cost is a barrier, not an extra round trip.

**And `uncertain` is a real member.** A crash after the pipe write but before
durable settlement leaves cowork unable to say whether the worker received
anything, and it says exactly that. The same discipline as
`persistence_uncertain`: absent evidence is never filled in with success.

**The initial task is turn 1, explicitly.** A caller obtains
`awaiting-reply-to-turn: 1` from `status` or `wait`. There is no absent, zero,
wildcard or "latest turn" shortcut — every one of those is the ambiguity the
expected-turn-id exists to remove, reintroduced as a convenience.

**Expected turn ids are concurrency tokens, NOT authorisation secrets.** Their
guessability is harmless only because the trust domain already answers who may
talk to this station — the same invariant `capabilities` wrote down. If
unauthorised conversation access ever matters, it is prevented at the station
boundary and never by making a turn id hard to guess.

## Still open

The terminal mapping above is round 4's answer and has not itself been
reviewed. The numbered red matrix is deliberately withheld until it is.

## v6 — BUILDABLE (round 5), with the cause made structural

The terminal mapping survives, and the closing round added the one thing that
makes it honest: **the cause is not optional provenance a caller may ignore.**

```
  state: timed_out                    state: cancelled
  timeout-limit: turn                 cancellation-cause: input_delivery_fault
  timeout-phase: input_delivery
```

**A bare `timed_out` or bare `cancelled` record is INVALID.** That was my own
worry in round 5 — two facts wearing one word, resting on a field nobody is
required to read — and requiring the fields structurally is what answers it.
The word is not doing the work alone.

`timeout-phase` also settles the rest of my objection: this is not a fourth
deadline wearing the same name, it is one of the three, and the phase says
which part of the turn the per-turn limit expired in.

And `cancelled` survives the objection I raised against it. It already covers
orchestrator-caused endings beyond an explicit caller cancel — owner loss is
one — so the word was never "somebody asked for it". The closed cause is what
stops it reading that way.

**The red matrix is 242 numbered items**, consolidated across all five rounds:
reviewed drivers, framing, frozen fingerprints, turn identity, every stale
operation race, admission-only reply semantics, asynchronous writing, the
three deadlines, terminal races, the journal's settlement and uncertainty,
`finish`, the shipped-tool migrations, launch integrity, output separation,
and real-process journeys over the MCP wire.

---

**Five rounds, five no-builds, and the shape that survived is not the one I
started with.** v1 was a held pipe and a mode. What ships is a reviewed driver
whose fingerprint freezes into the dispatch, a turn identity that every
operation must name, an acknowledgement that says admission rather than
delivery, three deadlines, a four-way terminal mapping whose cause is
structurally required, and a journal that admits when it does not know.

## v7 — the decisions the red set was silently making

An independent coverage review bounced the red set, and the useful half of what
it found was not missing tests: it was **five things the tests depended on that
this design never decided.** A test written against an undecided thing gets
"fixed" to match whatever the implementer chose, which is the same as never
having written it. So they are decided here, before green.

### 1 · `wait` wakes on `awaiting_input`

Nine of the twelve red files use `wait` to reach a turn boundary. `Registry.wait`
today wakes only on `isFinished` — so without this, they would each burn their
timeout and then assert against a `running` record, and the whole set would go
red for a reason that has nothing to do with what it tests.

**`wait` returns when the dispatch can make no further progress without the
caller.** That is the sentence; terminal states and `awaiting_input` both satisfy
it. It is a widening, not a change: a one-shot dispatch never enters
`awaiting_input`, so nothing shipped moves. That last part is a claim, and it
needs its own test rather than an argument.

### 2 · `COWORK_TURN_PATH` is injected only for an interactive dispatch

The turn channel cannot reuse the declaration channel: `WorkerDeclaration` is one
`declaration.json` per dispatch, and a session declares a result per turn.

But `TheChildIsBornCleanJourney` pins the child environment to an exact list, and
its comment says exactly why: *"nothing leaked" is satisfied by a build that
quietly ADDS something nobody reviewed.* That test is right, and it is not to be
moved. **The variable appears only when the dispatch is interactive** — so the
shipped exact set stays true for one-shot workers, which is what it tests, and a
sibling test pins the interactive set as those eight plus this one. A conditional,
declared, tested addition is not the quiet one that test exists to catch.

### 3 · The argument is `expected_turn_id`

Snake case, because every argument cowork already takes is snake case
(`max_rows`, `timeout_seconds`). Record LINES stay kebab (`in-response-to-turn`,
`turn-id`). The two vocabularies are different surfaces and have never matched.

### 4 · Four causes, four distinct refusals

A build that refuses everything with one message must not pass. A turn of `0`, an
absent turn and a wildcard are **not stale turns** — they are malformed
arguments, refused at a different gate for a different reason, and a test
demanding `staleTurn` for them would be demanding the wrong refusal.

```
  staleTurn      the session has moved past the turn named
  unknownTurn    a turn number never minted — 0, negative, beyond current
  malformedTurn  present, but not an integer
  (no token)     absent entirely — the ordinary "needs an X, as a Y" refusal
```

### 5 · `cowork-session-v1` is the driver specification

It was written down in a test file's comment. Line-delimited JSON frames on
stdin, one whole frame per turn; the result appended to `COWORK_TURN_PATH` and
sealed with the existing `COWORK_DECLARE_TOKEN`; the pipe closed only at the end.
Every framing obligation is written against it, so if green picks a different
frame the framing tests are rewritten wholesale — which is the same as not having
had them. It satisfies the reviewed-driver requirement: a protocol family, not a
vendor name.

### And one thing the review found that is not a decision

Nine red tests **passed against a tree where none of this exists**, because they
assert that a refusal happened and the server refuses `reply` as an unknown tool.
The fix is not to name the refusal harder. It is that each must first drive the
session to a real `awaiting_input` and then assert **the session did not move** —
which is the obligation those tests were always about.

## v8 — `wait` needed one more clause, and the tests found it

v7 said `wait` returns when the dispatch can make no further progress without
the caller. Running it proved the sentence was half a rule. Two deadline
journeys reached `awaiting_input` at roughly t=0.2s, `wait` returned there, and
`status` was asked before either bound could fire — so a session that should
have expired on its input-wait bound reported `awaiting_input` instead, and the
bound became unobservable.

The missing clause is about a call that begins where it would end:

```
  already terminal        → return AT ONCE. nothing will ever change.
  reaches awaiting_input  → return. it is the caller's turn.
  ALREADY awaiting_input  → WAIT. the state can still change, and a caller
                            who already holds the turn is asking what
                            happens NEXT — the next turn, or a bound.
```

Returning at once in that third case would spin a caller who asked a reasonable
question, and it would make two of the three deadlines unreachable through the
only tool that can observe them.

One-shot dispatch is untouched by every clause: it never enters `awaiting_input`
at all, and the test that pins that stays green.

## v9 — the cause rule was right, and it was applied to bytes that predate it

Two independent reviews read the shipped code. The serious finding is one
neither the design nor the tests could have caught, because every fixture plants
the new fields:

**Every `cancelled` or `timed_out` record already on a user's disk becomes
unreadable.** Reproduced against the real binary, on a record of exactly the
shape yesterday's cowork wrote:

```
  status   fault: the dispatch could not be read:
           "cancelled carries no cause, and a bare one is
            two facts wearing one word"

  list     error: undecodable
           detail: the bytes on disk do not rebuild into a
                   dispatch record this build can read
```

The stored version was already 3 before this slice and was not bumped, so there
is no way to tell an old record from a damaged new one — and the decoder's own
docstring says the hand-written decode exists precisely so a user's existing
dispatches do not become unreadable on upgrade. The rule broke the promise the
file was written to keep.

**The rule stays; the version gate is what was missing.** `currentVersion`
becomes 4, and a cause is demanded only of a record claiming to be version 4 or
later. A version-3 `cancelled` decodes with no cause, because that is what a
correct writer of that era wrote. The rule remains total over everything any
current writer produces, which is all it ever needed to be.

And the same asymmetry is worth naming: the record is validated on the way IN
and not on the way OUT, so a bad writer succeeds and every later read fails.
Write-succeeds / read-fails is the worst shape this rule could have. The
validation belongs at both ends.
