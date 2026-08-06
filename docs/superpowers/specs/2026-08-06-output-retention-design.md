# Output — retention first, then the tool

## What the spike found, and why this is not the slice it looked like

`output` was framed as "add a paged, filterable read tool." The code says that
tool would have almost nothing to read.

```
  RetainedOutput = two flat text blobs
                   standardOutput · standardError

  Transcript.budget = 2000 bytes      ← not 2 MB. two thousand.
  kept TAIL-first, head discarded
  not configurable

  no entries · no sequence numbers · no timestamps
  no turn context · frozen once, at the end
```

A worker that emits 50 MB and fails leaves the **last 2 KB**. Paging is moot.
Cursors have nothing to number. Live polling is not supported by the shape: the
transcript is frozen and handed out once, at the end. So the work is roughly
**70% capture path, 30% tool**.

The one thing already right is **tail-first**, and the reason is recorded in the
code rather than assumed: truncation used to keep the HEAD, so a worker that
echoed its own prompt filled the budget with the caller's own words and dropped
the actual error. That was measured on a real failure in the build being
replaced.

---

# v2 — after round 1

**Round 1 returned NO-BUILD with eleven findings, and it was right.** v1 asked
four questions and got a straight answer to every one, plus seven problems it
had not seen. The reframings below are the design now; v1's questions are kept
at the bottom because the answers are what changed the shape.

## The feature I was most excited about is cut

**Turn filtering is gone from v1.** Not renamed — cut.

The stamp records the turn cowork was on when it **read** the bytes. Read time
is a function of worker buffering, pipe scheduling, cross-descriptor callbacks
and disk backpressure. It is not a causal boundary. So a worker that buffers
during turn 1 and flushes after the caller's turn-2 reply produces bytes cowork
would label "turn 2" that turn 1 caused.

Cowork's central rule is that it refuses rather than guesses. A feature called
"per-turn output" that attributes bytes by read time breaks that rule in the one
place it would be most trusted. Renaming the field prevents one wording error;
it does not make the feature honest.

What survives is the weak fact, named so it cannot be mistaken for attribution:
**`cowork_turn_observed`** — the turn cowork was on when these bytes were read,
offered as context, never as "output from turn N", and absent entirely for a
one-shot dispatch. Turn filtering returns only if a backend protocol supplies an
authenticated turn boundary, and `cowork-session-v1`'s sealed turn declaration
marks a turn's COMPLETION rather than which bytes belonged to it — so it does
not qualify today.

## The physical unit is a segment, and its boundary means nothing

The missing fourth framing. Not per-read, not per-line, not windowed:

**Fixed-maximum-size capture segments.** Raw bytes, an explicitly cowork-created
boundary, and the record says outright that the boundary is semantically
meaningless. A segment carries its descriptor provenance and an absolute
byte/sequence range. An oversized single write is split before persistence, so
segment size is bounded by construction.

Lines and protocol frames become **derived views**, and only where cowork
actually parsed and validated the boundary. Nothing is called a frame because it
looked like one.

Bytes leave over the wire as **base64 with an explicit `content_encoding`**, or
as a clearly-marked lossy text view produced by a streaming decoder that carries
state across segment boundaries and reports replacement and truncation. JSON
cannot carry arbitrary bytes as a string, and a per-segment decode would emit
replacement characters wherever a UTF-8 scalar spans two reads.

## Capture completion is its own durable state

**A terminal worker outcome and complete output are different facts, and the
first must not imply the second.** Process exit, pipe EOF, callback quiescence,
successful file writes, metadata publication and durable settlement are six
different events. Freezing on process exit loses the late-drained final
diagnostic — precisely the bytes tail-first retention exists to preserve.

So `output_complete = false` may stand beside a terminal state. Output becomes
immutable only once every captured descriptor has reached its defined close
condition, every capture callback has drained, every accepted byte is durably
published, and the final committed watermark is stored **with** the terminal
claim.

A descendant inheriting stdout keeps a pipe open after the supervised process
exits. That case gets a stated boundary rather than an unbounded wait: contain
it, force the close, or finish with an explicit `capture_incomplete` fact.

## Files and metadata are two durable objects, so they need a commit protocol

Segment files written to a temporary name carrying length, sequence range,
descriptor source, checksum and schema version; `fsync`ed; atomically renamed;
and only then published in the durable record. **Sequence numbers are assigned
at that one serialized publication point** — never before the asynchronous
write, or a stalled stdout write leaves sequence 42 unpublished behind a ceiling
of 43 that a caller has already been handed.

Every crash point gets a defined recovery, the next sequence derives from
committed data rather than volatile state, and the whole set —
write / rename / fsync / record-commit — is fault-injected.

## Tail and follow are different operations

Every response carries a committed **`retained_floor`** and
**`published_ceiling`**. A cursor is opaque and bound to dispatch identity,
filter set, direction, schema and redaction version, scan position, and a
snapshot ceiling.

- **Tail** freezes a ceiling and pages backward from it, so an append cannot
  move the anchor underneath a caller.
- **Follow** advances forward from an absolute committed sequence.

A ceiling of N is never published until every accepted sequence at or below N
has either committed or been durably recorded as loss. An empty filtered page
advances the scan cursor past what it examined, rather than parking on the last
returned item and rescanning the same range forever.

v1's three-valued stale-cursor answer survives and is now sufficient: a cursor
below the retained floor gets an explicit gap and the new floor, not a generic
invalid-cursor error.

## Draining is separate from persistence

If a pipe-read callback waits on disk, the pipe fills and **the worker blocks** —
cowork would be changing the dispatch it exists only to supervise. So draining
and durable persistence are separated by a strictly bounded queue with a stated
overload policy, and cowork never stops draining by accident.

Storage failure is its own fact. `capture_fault`, with the affected sequence and
byte ranges — distinct from budget eviction, queue overflow, write failure,
corruption recovery and administrative deletion, because a caller acts on those
differently. A partial write cannot be represented by one retained/lost bit.

## stderr gets a reserve, because a global tail defeats its own purpose

Tail-first exists to keep the final error. One global tail ordered across sources
throws that away the moment a worker prints a fatal message on stderr and then
floods stdout: the diagnostic is evicted by noise that arrived after it.

So allocation is explicit rather than implied by one number, with a bounded
reserve for stderr and for cowork's own capture facts. Where a global cap
arbitrates, the eviction policy is written down and per-source loss ranges come
back with the page.

## Source and kind are orthogonal

`stdout` and `stderr` establish **provenance** and nothing else. They do not
establish that bytes are user-facing text, a protocol envelope, a declared
result, a tool event, or a cowork-generated capture fault.

So: **`source_descriptor`** for what was observed, and **`kind`** only where
cowork has evidence for a classification. Raw bytes stay `raw_stream`. Something
becomes `protocol_frame` only after a successful parse under a named backend
contract. A declared result and cowork's own loss facts are first-class typed
records, never synthetic stdout. A filter naming a semantic axis is refused when
the backend cannot establish it.

## The budget is a system-wide quota, not a per-dispatch number

A per-dispatch cap times an unbounded number of dispatches is unbounded — and
terminal immutability makes the accumulation permanent without a lifecycle. So:
a system-wide quota, a per-dispatch cap, a maximum live capture commitment, a
retained-dispatch count or age, a free-space reserve, and defined purge
semantics.

Metadata is budgeted too, or a worker emitting one byte at a time recreates the
`record.json` problem in a new place. Fixed-size extents bound the metadata
count by retained bytes, and old loss collapses into interval facts rather than
one tombstone per evicted segment. Compaction's transient cost — old file plus
new file plus arriving bytes — is budgeted rather than assumed free.

Hard inequalities, validated at load rather than described as "coherent":
`0 < segment_payload <= page_payload <= retained_payload`, with envelope
overhead budgeted separately. Zero, negative and overflowing values are refused
at configuration load. And a progress rule, so a reader can never be stuck:
every successful non-terminal page call either advances the scan cursor, reports
a loss gap, or states through a returned watermark that no committed data
exists.

## The threat model, stated rather than implied

Excluding a `contains` filter was right and is not a confidentiality model.

**Redaction here protects against accidental literal disclosure by a
non-adversarial worker. It is not a defence against active exfiltration, and
this design does not claim otherwise.** No content redactor can stop a worker
that has secret access from encoding data into output length, descriptor choice,
timing or exit behaviour.

What follows concretely: raw file offsets are never public cursors — tokens are
opaque and carry only what resume and loss reporting need. Page limits and counts
are defined as applying before or after redaction rather than left ambiguous. The
redaction policy version is pinned into the cursor and the snapshot. Exact raw
lengths are suppressed or bucketed where they are not required, because raw
coordinates reveal original lengths and redaction positions on their own.

---

## Where the bytes live

**`~/.cowork/dispatches/<id>/output/` — files under the existing gated root, with
the record holding only metadata.**

Files rather than inline is the unlock: the 2000-byte budget exists because
output sits inside `record.json` today, and nobody wants a 50 MB blob re-parsed
on every `status`.

Under `~/.cowork` rather than inside the project, and the alternative was
considered rather than dismissed. Storing output in the workspace's own
`.cowork/` reads well — the bytes live where the work happened — and four things
kill it:

```
  ① workspace: null is FIRST-CLASS. "Start it wherever cowork is" is a
     documented option, and those dispatches have no project to live in.

  ② the workspace is CALLER-SUPPLIED. The previous slice found a workspace
     hijack — a repo holding a file named `claude` decided which program ran.
     Writing PROTECTED material into a directory the caller named runs that
     trust the wrong way round.

  ③ a `.cowork/` inside a repo gets COMMITTED. Worker output holds task text,
     tool results and sometimes credentials; that is a leak waiting on one
     forgotten ignore line.

  ④ ONE RECORDS ROOT IS ONE TRUST DOMAIN, ownership- and symlink-checked and
     refused by name before a single tool is served. A repo directory is far
     likelier to be synced, shared or symlinked than `~/.cowork`, and
     per-project roots multiply the domains that gate exists to protect.
```

Discoverability is answered without moving the bytes: the record already carries
the workspace and `list` already filters on it, so `list --workspace <path>`
then `output <id>` gets there. **The trust argument survived review; it does not
prove the file-creation path is symlink-safe, and that needs its own test.**

## What v1 asked, and what came back

- **The entry boundary** — answered: fixed-size segments, boundary explicitly
  meaningless, binary-safe representation on the wire. Per-read framing is
  honest only as "one callback read event" and was not accepted as the model.
- **Tail-first versus a resumable cursor** — the tension is real; terminal
  immutability is *part* of the answer, not the whole of it, and it is unsafe to
  treat process exit as proof of capture completion. Committed watermarks and
  snapshot semantics are what close it.
- **The turn stamp** — a mirage, and cut. See above.
- **The excluded content filter** — correct, and insufficient on its own without
  the threat model now written down.

---

# v3 — after round 2

Round 2 returned NO-BUILD with eleven more findings. The decisive one is the
question I asked it, answered: **I had promised four things that cannot all hold
at once.**

## The impossible promise, and which guarantee yields

```
  never block the worker          ┐
  keep the queue strictly bounded ├─ under sustained persistence failure,
  never silently drop             │  AT MOST THREE of these can hold
  durably report every loss       ┘
```

Once the queue is full there are exactly three physical moves: stop reading and
block the worker; read into unbounded memory; or discard. Discarding is honest
only if the loss fact itself commits durably — and the persistence path is the
thing that failed. An in-memory counter is not durable and dies with the process.

**The guarantee that yields is exact durable accounting.** In priority order:

1. **Keep draining.** Blocking the worker would mean cowork changing the dispatch
   it exists only to supervise.
2. **Discard by a deterministic, stated policy** when the queue is full.
3. **Account for the loss in bounded memory**, and try to publish it through an
   independently reserved emergency path.
4. **Admit `capture_gap_unknown`** when storage failure and a crash together
   destroy the accounting.

An unquantified gap that says so is truthful. An exact range invented after the
fact is not, and inventing one is the failure this whole system is built to
avoid.

## Two identities, because one cannot do both jobs

v2 assigned sequence at successful publication and then promised loss ranges for
bytes discarded *before* publication. Those bytes have no publication sequence.

- **Observation position** — per source descriptor, assigned **synchronously in
  the drain path**, before enqueue or drop. This is the coordinate captured and
  lost byte intervals are reported in.
- **`publication_sequence`** — assigned only at durable commit, and named to say
  what it is: **stable pagination order, not observation order**. No merged
  chronological stream is offered unless a backend supplies an authenticated
  ordering envelope.

## Capture settlement is a state, not a boolean

`output_complete: false` conflated three things a caller acts on differently:
still settling, settled-and-permanently-incomplete, and ownership lost.

```
  pending                              still draining; waiting may succeed
  complete                             every byte accounted for
  incomplete(reason, watermark|gap)    settled; no more bytes are coming
  indeterminate(reason)                cowork does not know, and says so
```

Two waits, explicitly: **worker-terminal** and **capture-settled**, with separate
deadlines. `list` exposes both the worker outcome and the capture settlement,
because one does not imply the other.

## The rest, decided

- **Capture lease with a durable fencing epoch.** Every publication, settlement,
  recovery mutation and purge proves the current epoch. Readers coexist; only an
  owner mutates; recovery takes ownership only after proving the old owner gone.
- **The full durable ordering**: create temp safely → write → `fsync(temp)` →
  rename → **`fsync(parent directory)`** → commit and sync record metadata.
  Recovery validates referenced segments and classifies a missing file as
  corruption or indeterminate loss — it never silently lowers the ceiling.
- **"Capture-sealed", not immutable.** Purge and quota eviction can still remove
  a terminal dispatch's bytes, so the honest claim is that capture is sealed
  against new bytes — not that the data is permanent. Every page may return an
  administrative-deletion gap, and purge atomicity covers metadata and files
  together.
- **Derived views carry boundary truth**: `prefix_missing`, `suffix_missing`,
  `decode_started_without_prior_state`, plus source byte intervals. A retained
  suffix is never labelled a complete line. Otherwise the lying boundary simply
  moved from storage into the view layer, where it is harder to see.
- **Reserves are bounded minimum protected tails**, not semantic trust in a
  descriptor — with borrowing, reclaim order, minimum forward progress per active
  source, and a separately capped fact budget so one worker cannot monopolise the
  system-wide reserve.
- **Redaction is a stream transform over a frozen raw snapshot**, with a stated
  maximum context requirement and overlap windows; an undecidable suffix is held
  until the next chunk or the final boundary. Where the required context was
  evicted, the answer is redaction-indeterminate — never the plaintext.

## `cowork_turn_observed` is cut too

I kept the weak fact as context after cutting turn filtering. Round 2's answer to
"did I overcorrect, or should this go as well" was unambiguous: it goes. It has
no demonstrated decision value and its name still invites the misreading the cut
was meant to prevent. At most it survives as an opt-in internal diagnostic — a
local state sample with a timestamp, no turn-oriented query surface — and a
schema test proves no public filter, grouping or "turn output" label can be
built from it.

## Settled, and not open to a later round

**Cowork never slows, blocks or kills a worker to preserve its own accounting.**

Round 2 offered the alternative — backpressure or contain the worker, keeping
exact durable loss accounting at the cost of changing the dispatch — and round 3
was asked to argue it as strongly as it could. The answer does not depend on how
good that argument turns out to be.

Cowork exists to observe a dispatch and report truthfully what became of it. A
supervisor that throttles or kills the thing it is watching, in order to keep its
own books tidy, has changed the outcome it is reporting on — and the report is
then about a run that only happened that way because cowork interfered. That is
a worse failure than an honest gap, because it is invisible in the result.

So the priority order stands: keep draining, discard by a stated policy, account
in bounded memory, and admit `capture_gap_unknown` when a storage failure and a
crash together destroy the accounting. **This is a principle, not a trade-off to
be re-weighed when a later round makes a sharper case for the other side.**
