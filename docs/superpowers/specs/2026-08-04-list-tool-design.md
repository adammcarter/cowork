# `list` — design for review, v2 after framing

cowork-v2, branch `milestone-1-skeleton`. One bite-sized deliverable: the
`list` tool.

## The frame, decided by the owner

**`list` answers "what is this server working on".** Its scope is the dispatches
THIS cowork process started — live and ended — and nothing else.

That choice resolves two questions v1 of this document could not:

- **No ordering problem.** A server's own dispatches are naturally few, bounded
  by its lifetime. There is nothing to sort and nothing lost by not sorting.
- **No cap needed**, and therefore no cap that could hide the very dispatch
  somebody is hunting for.

And it accepts one miss, deliberately: **work started by a PREVIOUS server is
not listed.** That is stated rather than hidden, and it has a consequence in the
ADR — see below.

## What it has to be

ADR 016 clause 2: **`list(scope?) -> records`** — *"List dispatches for the
authenticated client context by default, or the explicit station-wide scope."*

Clause 7: `list` is **read-only**, with `status`, `output` and `wait`.
Clause 13: it is not fleet state, ranking, or an event tail in disguise.

**The default this slice builds is the "authenticated client context" half.**
The station-wide scope is not built. That is not a silent omission: a caller
asking for a scope this build cannot serve is REFUSED BY NAME, never given the
narrow answer as though it were the wide one. Cowork does not silently degrade
an operation (clause 4), and answering a station-wide question with one
server's records would be exactly that.

## The consequence I want judged

**ADR 016 clause 9 says a caller that lost a `dispatch` response must "inspect
`list` for the current lineage".** With this scope, that works when the server
is still alive — the dispatch it just started is its own. It does NOT work when
the response was lost *because the server died*: the caller reconnects to a new
process, and the work it is hunting belongs to a dead epoch and is invisible.

So this slice serves clause 9 partially, and the gap has a name. The question is
whether that is an acceptable staging or a contradiction that has to be resolved
before shipping the tool at all.

## What already exists

- `FileSystemDispatchRecords.identifiers()` — every dispatch directory in the
  root. Internal, unordered, hidden names skipped so `.epochs` and `.committed`
  are never mistaken for dispatches. Already used by `Ownership.sweep`.
- `record(_:)` — the public unlocked read, which also joins the commitment
  marker to qualify a `complete` settlement.
- `Registry` holds `live` (slots) and `guardians` for the current process, and
  an `owner: Epoch` — the only identity this build has.

So "this server's dispatches" has two candidate sources: the registry's own
in-memory knowledge, or the store filtered by epoch. They differ: the registry
forgets a dispatch once it settles and releases its slot, the store does not.
**The store filtered by this process's epoch is the honest one** — it survives
settlement and cannot disagree with `status`.

## Spike — done, and it moved the design

Measured on this machine against a synthetic store: full directory scan, one
record read each, one marker `stat` each. Python, so an upper bound on the I/O
rather than a Swift benchmark — the syscall count is identical.

```
    100 records      2.3 ms
   1000 records     23.0 ms
   5000 records    110.9 ms          linear, ~22µs a record
```

Time is not the problem. **Payload is.** That fixture was 20 MB on disk for
5000 records, almost all retained transcripts — each record carries its worker's
captured output up to the retention budget.

This matters even under the narrow scope: `list` must read every directory in
the root to find the ones this epoch owns, so a shared root full of other
servers' history is scanned even when the answer is three rows. And a `list`
that returned records the way `status` renders them would hand back every
transcript it matched.

## What I propose

**A summary per dispatch that is actually useful, and never the full record.**

```
list() -> [ {
    id, backend, state,
    task,                     ← WITHOUT THIS THE TOOL IS USELESS
    workspace,
    verdict? { state, strength },
    containment, settlement, generation, persistence
  }, … ]
```

```
  d_A1B2  claude  running      "fix the flaky auth test"     ~/repos/app
  d_C3D4  codex   running      "port the parser to Swift 6"  ~/repos/lib
  d_E5F6  claude  needs_input  "which schema should I use?"  ~/repos/app
```

**The task and workspace are the point.** An earlier draft of this document
listed identifiers, states and evidence and no task — three running dispatches
would have been three indistinguishable rows. A list you cannot read is not a
list.

It also settles most of what round 1's finding 1 objected to. A caller who lost
a `dispatch` response calls `list`, sees the work, recognises it by its own task
text and workspace, takes the identifier and proceeds to `cancel` or `wait`.
That is the recovery case as it actually happens. What remains genuinely
unresolvable is the narrow one: two dispatches with the SAME task, backend and
workspace are indistinguishable, and a lost `send` still writes no row. Those
are named rather than claimed.

No transcript, though. `status` stays the way to read one dispatch in full and
`output` the way to read its text.

**Scope: this process's epoch, from the store.** Not the registry's live table,
because that forgets settled work and would make `list` and `status` disagree
about a dispatch that finished a second ago.

**`scope: "all"` is REFUSED by name**, not silently narrowed. It is a real
argument in the ADR and this build cannot honour it.

**Unordered, and says so** — records carry no timestamp anywhere, and ADR 016
clause 3 says callers infer no ordering from identifiers. Adding a `createdAt`
is a record-schema change with a versioned decoder and a durability story, and
it belongs to its own deliverable.

**A damaged record is reported in place, not fatal.** `Ownership.sweep` already
passes over one unreadable record rather than abandoning every other owner's
work; one corrupt directory must not make `list` useless.

## What I want attacked

1. **Is the partial service of clause 9 acceptable staging or a contradiction?**
   The tool's stated justification in the ADR is recovery, and the crash case is
   exactly when recovery matters most.
2. **Is "this process's epoch" the honest reading of "authenticated client
   context"?** It is the only identity the build has. But an MCP stdio server
   serves one client, so client and process coincide here by accident rather
   than by design — does that matter?
3. **Is refusing `scope: "all"` right, or should the parameter simply not exist
   yet?** A refused argument advertises a capability; an absent one does not.
4. **Is a summary type a violation of clause 2's `-> records`?** Is narrowing
   the return mine to decide, or does it need the ADR changed?
5. **Does scanning a shared root to answer a narrow question have a failure mode
   I have not seen** — other servers mid-write, a directory reserved but not yet
   recorded, a record whose epoch field is absent?
6. **Is "unordered" caller-hostile enough to force a timestamp now** rather than
   in a month?
