# `list` — design for review, v4

cowork-v2, branch `milestone-1-skeleton`. One bite-sized deliverable: the
`list` tool.

## The frame changed, and the contract is why

Three rounds argued about a `list` scoped to **this process's own dispatches**.
Three rounds returned no-build with the same first change underneath every one
of them: that tool is not the tool ADR 016 accepted, and changing a core tool's
meaning takes a superseding ADR (clause 11).

Rather than write that ADR, **the scope has been widened to the one the ADR
already asks for.** Checked in the source, not recalled:

```
  clause 2   list(scope?) -> records
             "List dispatches for the authenticated client context by
              default, or the explicit station-wide scope."

  clause 9   a caller that loses a dispatch/send/follow_up response
             "must treat retry as ambiguous, inspect `list` for the
              current lineage, and must not blindly issue the same
              write again expecting deduplication."

  clause 11  "Breaking a core tool name or meaning requires a
              superseding ADR and protocol-version change."
```

**`list` returns every dispatch in the records root** — live and ended, started
by this cowork process or by one that died before it. That is what clause 2
describes, so no ADR moves and no contract is quietly replaced.

It also buys the thing the narrow version could not do. Clause 9's caller lost
its response *because the server died*; it reconnects to a replacement process
and its work is still there.

**The two scopes coincide, and I say so rather than dress it up.** This build
serves one MCP client over stdio, one client per process, one records root. So
the "authenticated client context" and the station are the same set of records.
`scope` is accepted and both values resolve identically; the schema states that
plainly instead of implying a distinction the deployment does not have.

## What that costs, and what pays for it

The narrow scope's only real attraction was that it made two problems vanish by
assumption. Widening brings them back honestly:

```
  UNBOUNDED SET     history has no natural end        →  PAGING, not a cap
  NO ORDERING       records carry no timestamp        →  stated, not faked
```

**Paging, not a cap.** A cap can hide the very dispatch somebody is hunting
for, and clause 9 makes hunting the point. A page cannot hide anything — it
defers. The page object carries **both a row budget and an encoded-byte
budget**, an opaque cursor, and no exact total.

**Order is deterministic and carries no meaning.** Traversal is by opaque
identifier, lexically. That is stable enough to page over and says nothing
about time — ADR 016 clause 3 already forbids callers inferring order from
identifiers, so this adds no new promise. A `createdAt` is a record-schema
change with a versioned decoder and a durability story, and it is its own
deliverable.

## The row

```
list(scope?, cursor?) -> {
    rows: [ … ],
    nextCursor: String?          ← absent means the traversal is finished
}
```

```
  row = { id, backend, state,
          task, workspace,
          verdict? { state, strength },
          containment, settlement, generation, persistence }
```

```
  d_A1B2  claude  running    "fix the flaky auth test"     ~/repos/app
  d_C3D4  codex   running    "port the parser to Swift 6"  ~/repos/lib
  d_E5F6  claude  cancelled  "old job from yesterday"      ~/repos/app
```

**The task and the workspace are the point.** An earlier draft listed
identifiers, states and evidence and no task — three running dispatches would
have been three indistinguishable rows. A list you cannot read is not a list.

**No transcript.** `status` reads one dispatch in full; `output` reads its text.

**Evidence keeps its strength.** A verdict carries both its value and how it
was established. Containment, settlement, generation and persistence are
separate facts and stay separate. Nothing unestablished is encoded as success —
it is encoded as unknown.

**A damaged record is a tagged row, never fatal and never silently a success.**
Specific cases — unreadable, undecodable, membership unknown — not one flat
"corrupt". `Ownership.sweep` already passes over one bad record rather than
abandoning every other owner's work, and `list` must not be less robust than
the sweep it shares a store with.

## What this deliberately does NOT claim

**`list` does not prove a lost write was accepted.** A row matching your task,
backend and workspace proves *some* matching dispatch exists. It does not prove
it is the one whose response you lost — and the trap is sequential as much as
concurrent: an identical dispatch you ran yesterday and finished is still in
the list today, indistinguishable from the one you just issued.

That is not a gap this design opened. ADR 016 clause 9 says exactly this: retry
is ambiguous, and v1 has no caller idempotency token. `list` gives the caller
recognisable candidates to inspect; it does not close the ambiguity, and it
must never be wired to a machine decision — no automatic retry suppression, no
"cancel the one that matches".

Two more, named rather than left to be discovered:

- **A lost `send` writes no row at all.** Nothing in `list` can speak to it.
- **A `follow_up` child has no link to its predecessor.** The lineage clause 9
  names is not reconstructable from these rows.

## The payload facts, measured rather than assumed

Round 3 called the read path a resource-exhaustion risk on the grounds that a
foreign record at "the output-retention limit" could exhaust the decoder. **I
checked, and the scale is wrong.** `Transcript.budget` is **2000 bytes**, and
`Transcript.keeping` at the single collection point in `Guardian` is the only
way output reaches a record. Two streams, so retained output per record is
about 4 KB, which matches the spike: 20 MB across 5000 records, ~4 KB each.

```
    100 records      2.3 ms
   1000 records     23.0 ms
   5000 records    110.9 ms          linear, ~22µs a record
```

So the scan is linear and cheap per record, and reading a whole record to
project a summary is affordable at these sizes. **What is genuinely unbounded
is the task**, which the caller supplies and nothing truncates. That is the
door the payload problem actually comes through, and it is the door paging is
placed in front of.

**Returning the task in full is a known, deliberately deferred hazard.** The
owner has queued the fix as the next slice: a bounded preview carrying the true
length, and display escaping so a newline in a task cannot forge a row and a
bidi control cannot move an identifier next to the wrong description. Until
then this row is not safe to interpolate into a rendered table, and the
structured response is the contract — not a formatted string.

## What I want attacked

1. **Does the widened scope actually discharge clause 2**, or is
   "authenticated client context" a distinction this deployment is papering
   over by declaring the two scopes identical?
2. **Is paging-not-capping right**, and are two budgets (rows and encoded
   bytes) enough, given a single row can still be arbitrarily large until the
   task preview lands?
3. **Is a cursor over lexical identifier order stable enough** when records are
   created and removed concurrently by other processes — can a page boundary
   drop a record that a caller would otherwise have seen?
4. **Is shipping with full task text defensible for one slice**, given the fix
   is queued and the response is structurally typed? Or does finding 6 make
   this a must-fix-now?
5. **Does listing every record in the root create a disclosure problem** this
   deployment does not already have, given `status` already returns one
   record's workspace to the same caller?
6. **ADR 018's `clean`.** Clause 10 names a containment value the code has no
   case for, and clause 17 defines settlement differently again. Both fields
   are in this row. Does that block the row's schema, or only a conformance
   claim about it?
