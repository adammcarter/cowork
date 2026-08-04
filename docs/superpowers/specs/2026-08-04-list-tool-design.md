# `list` — design for review, v5

cowork-v2, branch `milestone-1-skeleton`. One bite-sized deliverable: the
`list` tool.

## Scope: every dispatch in the records root

Three rounds argued for a `list` scoped to this process's own dispatches, and
three rounds returned no-build with the same first change underneath: that is
not the tool ADR 016 accepted, and changing a core tool's meaning is ADR work
(clause 11). So the scope widened to the one the ADR already describes. Read
from the source, not recalled:

```
  clause 2   list(scope?) -> records
             "List dispatches for the authenticated client context by
              default, or the explicit station-wide scope."

  clause 9   a caller that loses a dispatch/send/follow_up response
             "must treat retry as ambiguous, inspect `list` for the
              current lineage, and must not blindly issue the same
              write again expecting deduplication."
```

**`list` returns every dispatch in the records root** — live and ended, started
by this cowork process or by one that died before it. That is clause 2's set,
and it is what makes clause 9 work: the response was lost *because the server
died*, the caller reconnects to a replacement process, and the work is still
there.

## The trust boundary, stated because it was being assumed

The two scopes coincide here, and round 4 was right that "one stdio client per
process" does not by itself license enumerating everything in a shared root.
Several cowork processes can share one root. So the invariant is written down
rather than inferred:

```
  ONE RECORDS ROOT IS ONE TRUST DOMAIN
      every process that can open a records root, and every MCP client
      connected to one of those processes, is the same principal.
      root-wide enumeration of dispatch metadata is intended.
```

That is a policy choice and it is now visible. If a deployment ever puts two
principals on one root, `list` needs real client provenance and filtering, and
this paragraph is what will fail loudly rather than a silently over-broad
default.

**And `status` is not the precedent I claimed it was.** Round 4 is right:
looking up one record by an opaque full-strength identifier and enumerating
every record are different capabilities. The identifier is an incidental
barrier and `list` removes it. That is the intended effect of the invariant
above, not an accident, and it is why the invariant had to be stated.

## Every row is bounded — this changed since v4

v4 deferred bounding the task and claimed paging stood in front of it. **That
was wrong, mechanically.** Paging bounds a collection, never an element. Put
one 20 MB task in front of a 1 MB page budget and every available move breaks a
stated property: return it and the budget is a lie; skip it and advance and a
dispatch is hidden; skip it without advancing and the cursor never progresses;
fault the page and everything after it is unreachable.

So the bound moved into the row:

```
list(scope?, cursor?) -> {
    rows: [ … ],
    nextCursor: String?          ← absent means the traversal finished
}
```

```
  row = { id, backend, state,
          task { preview, bytes, truncated },
          workspace,
          verdict? { state, strength },
          containment, settlement, generation, persistence }
```

```
  d_A1B2  claude  running    "fix the flaky auth test"     ~/repos/app
  d_C3D4  codex   running    "port the parser to Swift 6"  ~/repos/lib
  d_E5F6  claude  cancelled  "old job from yesterday"      ~/repos/app
```

`preview` is bounded in bytes and truncated on a valid Unicode boundary;
`bytes` is the true encoded length and `truncated` says plainly that there is
more. The exact task stays where it always was, behind `status`. Every other
field is a fixed vocabulary, an identifier or a path — so a row has a maximum
size, and only then does a byte budget mean anything.

**The task preview is data and never an instruction.** It is another caller's
words arriving inside tool output that an orchestrating model will read. The
schema says so. Bounding shrinks the channel; it does not close it, and no
claim is made that it does. Escaping controls and bidi characters at every
render site is the next slice.

**No transcript.** `status` reads one dispatch in full; `output` reads its text.

**Evidence keeps its strength.** A verdict carries its value and how it was
established. Containment, settlement, generation and persistence are separate
facts and stay separate. Nothing unestablished is encoded as success — it is
encoded as unknown.

**A damaged record is a tagged row, never fatal and never a silent success.**
Specific cases: unreadable, undecodable, still initialising. `Ownership.sweep`
already steps over one bad record rather than abandoning every other owner's
work, and `list` must not be less robust than the sweep it shares a store with.

## What the cursor promises, exactly

Round 4 is right that lexical keyset paging over a mutable set is not a
snapshot, and that "paging cannot hide anything" was false as written. The
promise is narrowed to what the mechanism actually delivers:

```
  ✔ every record present when the traversal STARTED is returned
        identifiers are only ever added — never reordered — so nothing
        that already existed can move behind a cursor that has passed
  ~ a record created DURING a traversal may or may not appear
  ✔ a record removed ahead of the cursor is simply absent
```

**That is enough for clause 9,** and the reason is worth saying: the caller is
hunting a dispatch that existed *before* it started listing. Concurrent
insertions are the only thing that can be missed, and they are never the thing
being looked for.

A cursor is **a validated continuation token**, not in-memory state: a version,
the records-root identity, the last identifier, integrity-protected. Presented
to a different root, a different version, or after tampering it is refused by
name — `cursorInvalid` — never silently restarted and never silently narrowed.
A cursor therefore survives the very restart that makes `list` worth calling.

## The traversal, specified so it cannot go quadratic

Enumerate identifiers once, sort, seek to the cursor, decode forward only,
stop before either budget would be exceeded. No page rescans what an earlier
page already walked. A full traversal is one sort of the names and one decode
per record, not one scan per page.

Measured against a synthetic store — Python, so an upper bound on the I/O
rather than a Swift benchmark; the syscall count is identical:

```
    100 records      2.3 ms
   1000 records     23.0 ms
   5000 records    110.9 ms          linear, ~22µs a record
```

Retained output per record is about 4 KB, because `Transcript.budget` is 2000
bytes and `Transcript.keeping` in `Guardian` is the only path by which worker
output reaches a record. The earlier worry about megabyte transcripts was
wrong by three orders of magnitude. A defensive per-record pre-decode size
limit still goes in, because the task field is the caller's and nothing on the
write path truncates it.

## What this deliberately does NOT claim

**`list` does not prove a lost write was accepted.** A row matching your task,
backend and workspace proves *some* matching dispatch exists — not that it is
the one whose response you lost. The trap is sequential as much as concurrent:
an identical dispatch you ran yesterday and finished still reads identically to
the one you issued a second ago.

ADR 016 clause 9 says this itself — retry is ambiguous, v1 has no caller
idempotency token. `list` offers recognisable candidates to inspect. It is
never wired to a machine decision: no automatic retry suppression, no
"cancel the one that matches".

Two more, named rather than left to be found:

- **A lost `send` writes no row at all.** Nothing in `list` speaks to it.
- **A `follow_up` child has no link to its predecessor.** The lineage clause 9
  names cannot be reconstructed from these rows.

And one that is not mine to close: **ADR 018 clause 10 names a containment
value (`clean`) the code has no case for, and clause 17 defines settlement with
a different vocabulary again.** Both fields are in this row. The implementation
emits only what it can establish, so no runtime claim is false — but acceptance
will not claim ADR 018 conformance for those two fields while the ADR
disagrees with itself.

## What I want attacked

1. **Is the start-of-traversal guarantee actually sound?** It rests on
   identifiers only ever being appended and never reordered under a lexical
   sort. Is there a path — reservation, rename, recreation after removal — that
   breaks it?
2. **Does the stated trust invariant discharge findings 4 and 5**, or is
   writing it down insufficient without a mechanism that enforces it?
3. **Is a bounded preview plus true length enough for recognition**, given two
   long tasks can share an entire preview and differ only later?
4. **Does the integrity-protected cursor need a secret**, and if so where does
   it live across the restart the cursor is meant to survive?
5. **Is anything still unbounded in the row** — a workspace path, a verdict's
   diagnostics array, an error case's message?
