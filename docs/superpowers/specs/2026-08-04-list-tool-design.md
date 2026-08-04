# `list` — the design that gets built, v6

cowork-v2, branch `milestone-1-skeleton`. One bite-sized deliverable: the
`list` tool. Five adversarial rounds, five no-builds, and every one of them
took something out of this document that was not true.

## Scope: every dispatch in the records root

Rounds 1–3 argued for a `list` scoped to this process's own dispatches. All
three returned no-build with the same first change: that is not the tool ADR
016 accepted, and changing a core tool's meaning is ADR work (clause 11). So
the scope widened to the one the ADR already describes. Read from the source:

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
by this cowork process or by one that died before it. The two scopes coincide
in this deployment and the schema says so rather than implying a distinction
that is not there.

## The trust boundary — enforced, not just asserted

```
  ONE RECORDS ROOT IS ONE TRUST DOMAIN
      every process that can open a records root, and every MCP client
      connected to one of those processes, is the same principal.
      root-wide enumeration of dispatch metadata is intended.
```

Round 5 was right that writing that down does not make it true. Most of it
already is: `FileSystemDispatchRecords.init` creates the root `0700` **and
re-applies `0700` to a root that already existed**, with a comment saying
exactly why — the store is private or it is not. So a group- or world-readable
root does not survive opening.

Two gaps close in this slice: **a root owned by another account, and a root
that is a symlink, are refused by name at startup** rather than silently
served. Prose becomes a precondition with a test behind it.

**`status` was not the precedent I claimed.** Looking one record up by an
opaque full-strength identifier and enumerating every record are different
capabilities, and the identifier was doing real work. Removing that barrier is
the intended effect of the invariant above — which is why the invariant had to
be stated and checked.

## The traversal: stateless, and honest about it

v5 claimed every record present when a traversal started would be returned.
**That was impossible as specified,** for two independent reasons round 5 put
plainly: a record can be removed before its page is read, and a token holding
only the last identifier cannot preserve a set that was supposedly enumerated
once — after a restart the replacement process must enumerate again.

Of the two models available, this build takes the cheaper one:

```
  STATELESS KEYSET TRAVERSAL
      each page re-enumerates the current identifiers after the cursor.
      no snapshot, no server-side state, no expiry rules.

  ✔ deterministic order        lexical, over opaque identifiers, no chronology
  ✔ survives restart           the cursor is a value, not a memory address
  ✘ NOT exhaustive under concurrent mutation
        a record created or removed mid-traversal may or may not appear
```

**So `list` is best-effort candidate discovery, and clause 9 completeness is
not claimed from it.** A caller whose decision depends on having seen
everything restarts the traversal. That is the honest contract, and it is the
one clause 9 already sets when it says retry is ambiguous.

The guarantee is stated in **identifiers and observed generations**, never the
vague word "record". A directory reserved before its record is installed is
returned as an `initialising` row carrying whatever is established; a later
generation of that dispatch needs `status` or a fresh traversal. Suppressing
the initialising row instead would let the dispatch vanish behind the cursor
entirely, which is worse.

**Within one page-walk, no page rescans an earlier page's ground:** enumerate,
sort, seek to the cursor, decode forward, stop before a budget would be
exceeded. Full traversal is one decode per record, not one scan per page.

## The cursor

**A strictly validated continuation token — and not called integrity-protected,
because no secret exists to protect it.** Version, records-root identity, last
identifier. Every field independently validated. Tampering changes only where a
caller resumes, which the weak-consistency contract already permits; inventing
a persistent MAC key would be durable state with its own permissions, rotation
and multi-process story, and it would buy nothing this threat model needs.

Presented to a different root, a different version, or malformed, it is refused
by name — `cursorInvalid` — never silently restarted and never silently
narrowed.

## The row — every field bounded, no exceptions

Round 4 killed the deferral of the task bound with one mechanical argument: a
page budget in front of an unbounded row is not a budget. Put a 20 MB task
before a 1 MB page and every move breaks a promise — return it and the budget
is a lie, skip and advance and a dispatch is hidden, skip without advancing and
the cursor stalls, fault the page and everything after it is unreachable. There
is no fifth move.

Round 5 then pointed out that fixing only the task proves nothing, because a
damaged row carrying a raw decoder description recreates the same dead end. So
**the whole row is frozen with a maximum, and the page byte budget is required
to be at least one maximum row.** That is what makes paging total.

```
list(scope?, cursor?) -> { rows: [ … ], nextCursor: String? }
```

| field | bound |
|---|---|
| `id` | `d_` + UUID — fixed, 38 bytes |
| `backend` | bounded; a configured name longer than the bound is refused at config load, not truncated in the row |
| `state` · `containment` · `settlement` · `persistence` | fixed vocabularies |
| `verdict.state` · `verdict.strength` | fixed vocabularies |
| `generation` | integer |
| `task.preview` | bounded bytes, truncated on a valid Unicode boundary |
| `task.bytes` · `task.truncated` | integer · bool — the true length, said plainly |
| `workspace.path` · `workspace.truncated` | bounded bytes · bool |
| error rows | a **fixed error code** plus a bounded detail preview. Never a raw `localizedDescription`, never an offending-byte fragment |

**`verdict.diagnostics` is not in the row.** It is an unbounded array of
unbounded strings and it belongs to `status`, where one record is being read on
purpose.

```
  d_A1B2  claude  running    "fix the flaky auth test"     ~/repos/app
  d_C3D4  codex   running    "port the parser to Swift 6"  ~/repos/lib
  d_E5F6  claude  cancelled  "old job from yesterday"      ~/repos/app
```

**The task preview is data and never an instruction.** It is another caller's
words arriving inside tool output an orchestrating model will read. The schema
says so. Bounding shrinks the channel; it does not close it, and nothing here
claims otherwise. Escaping controls and bidi characters at every render site is
the next slice.

**No transcript.** `status` reads one dispatch in full; `output` reads its text.

**Evidence keeps its strength.** A verdict carries its value and how it was
established. Containment, settlement, generation and persistence are separate
facts and stay separate. Nothing unestablished is encoded as success — it is
encoded as unknown.

**A damaged record is a tagged row, never fatal and never a silent success:**
unreadable, undecodable, still initialising. `Ownership.sweep` already steps
over one bad record rather than abandoning every other owner's work, and `list`
must not be less robust than the sweep it shares a store with.

## Measured, not assumed

```
    100 records      2.3 ms
   1000 records     23.0 ms
   5000 records    110.9 ms          linear, ~22µs a record
```

Retained output is ~4 KB a record: `Transcript.budget` is 2000 bytes and
`Transcript.keeping` in `Guardian` is the only path by which worker output
reaches one. An earlier round's worry about megabyte transcripts was wrong by
three orders of magnitude. A defensive per-record pre-decode size limit still
goes in, because the task field is the caller's and nothing on the write path
truncates it.

## What this deliberately does NOT claim

**`list` does not prove a lost write was accepted.** A row matching your task,
backend and workspace proves *some* matching dispatch exists — not that it is
the one whose response you lost. The trap is sequential as much as concurrent:
an identical dispatch you ran yesterday still reads identically to the one you
issued a second ago. Two long tasks sharing a preview and a byte length are
indistinguishable in the row by design; the exact text is behind `status` and
the caller inspects candidates there.

`list` offers recognisable candidates. It is never wired to a machine decision:
no automatic retry suppression, no "cancel the one that matches".

Named rather than left to be found:

- **A lost `send` writes no row at all.** Nothing in `list` speaks to it.
- **A `follow_up` child has no link to its predecessor.** The lineage clause 9
  names cannot be reconstructed from these rows.
- **ADR 018 clause 10 names a containment value (`clean`) the code has no case
  for, and clause 17 defines settlement with a different vocabulary again.**
  Both fields are in this row. The implementation emits only what it can
  establish, so no runtime claim is false — but acceptance will not claim ADR
  018 conformance for those two fields while the ADR disagrees with itself.
  That is owner ADR work, flagged and not absorbed.

## Four things settled BEFORE implementation, not during

An independent coverage review found these unresolved. Each is a place where an
implementer would otherwise have picked whatever made a test green, which is
the wrong direction for a decision to travel.

**1 · The pre-decode limit and an oversized task do not contradict each other.**
The limit is a defence against a pathological file, never against a large but
legitimate task. It sits well above any real record. A record UNDER it with a
huge task comes back as a normal row with `task.truncated`. A record OVER it
comes back `unreadable`, with a detail saying it was too large to project —
never silently skipped. Two different outcomes, two different tests.

**2 · Only the FINAL component of the records root may not be a symlink.**
Intermediate ones are fine and must be, because macOS puts every temporary
directory under `/var`, which is itself a symlink to `/private/var`. A rule
reading "no symlink anywhere in the path" would refuse every root on the
machine.

**3 · An identifier is validated before it becomes a row.** `identifiers()`
returns whatever a directory in the root is called, and validates nothing. A
directory with a 4 KB name would otherwise carry that name into a row's `id` —
defeating the bound through the one field the row table declares fixed. A name
that is not `d_` + UUID is not a dispatch, and is skipped exactly as a hidden
name is.

**4 · The row spells it `settlement:`, and `status` is the one that moves.**
The review asked for one grammar between the two surfaces, and it is right —
but `Status.rendered`'s spelling (`output:`) is the wrong one to standardise
on: a list row also carries `persistence`, and `output:` beside it reads as a
transcript field rather than the settlement fact it is. The row uses the
accurate word. Renaming the line in `status` is deliberately NOT this slice —
it moves an existing tested surface — and is queued behind it.

## The tests this design owes

From the five rounds, the ones that must exist:

```
  BOUNDS      a task larger than a whole page budget, first / middle / last
              a maximum-length backend name and a path at the platform limit
              a damaged row whose underlying error is enormous
              → every one returns, the cursor advances, no row is hidden

  TRAVERSAL   insertion behind the cursor · removal ahead of it
              removal of the cursor row itself
              a reserved directory that becomes readable after the cursor
              server killed and restarted between every pair of pages

  CURSOR      a cursor from another root · a wrong version · malformed
              → cursorInvalid by name, never a silent restart

  TRUST       a root owned by another account · a symlinked root
              → refused at startup by name

  EVIDENCE    containment: unchecked with settlement: complete in one row
              → the two fields cannot be collapsed
  RECOGNITION two tasks sharing a whole preview and a byte length
              → both returned, neither selected
```
