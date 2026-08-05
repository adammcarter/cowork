# Filtering `list` — the frame

cowork-v2, branch `list-filtering`. The queued follow-up to `list` and its
escaping slice: narrow the listing by any column it already returns.

## The frame (decided by the owner)

**Filter by any column a row carries** — `id`, `backend`, `state`, task text,
workspace.

```
  list(task: "auth")
  ──────
  d_A1B2  claude  running  "fix the flaky auth test"
  d_E5F6  claude  failed   "AUTH middleware refactor"
```

**Task text matches by CONTAINS, case-insensitively** — a search box, not a
puzzle. Fuzzy subsequence matching was considered and refused: a three-letter
filter would match nearly everything, and a caller cannot predict what comes
back.

**Matching is against the RAW task, never the escaped rendering.** You search
the words you wrote. A caller filtering for `auth` must not have to know that
the row displays `\u{1B}` where their task held an ESC — the display grammar
is a rendering, and searching a rendering would make the filter an artefact of
how the row is drawn.

**Several filters AND together** — `backend: claude, state: running` means
both. And **no match is an empty page**: zero rows, no cursor, not an error.
An honest empty answer, the same one an empty store gives.

## The question the owner's frame leaves open

**A filter value that could never match anything** — `state: "runing"`, a
backend absent from the config — is indistinguishable from a filter that
simply found nothing. Both return an empty page. ADR 016 clause 4 says cowork
never silently degrades an operation, and answering a malformed question with
a well-formed empty answer is arguably exactly that.

The owner's decision stands: empty is the answer for no matches. What is NOT
yet decided is whether a value outside a closed vocabulary (`state` has a
fixed set; `backend` is enumerable from the config snapshot) is "no matches"
or "a question cowork cannot answer". This goes to review rather than being
settled unilaterally, because it is a contract question and the wrong answer
is silent.

## Spike — done, and it found the real problem

**Both existing page budgets only advance when a row is APPENDED.** Read from
`Listing.page(after:maxRows:)`, lines 463–484: the row cap is checked against
`rows.count`, and the byte budget against `spentBytes` — and a candidate that
is decoded and discarded increments neither.

```
  TODAY          every candidate decoded becomes a row → budgets fire → page ends
  WITH A FILTER  a discarded candidate costs a decode and buys no budget
                 → one call over a root of 100,000 records with a filter
                   matching nothing does 100,000 decodes and returns []
```

The escaping and bounds work spent five review rounds making a *page* bounded.
A filter reopens the same wound one layer down: the page is bounded, the
**scan behind it** is not.

**So filtering needs a third budget — an examination budget** — and that has a
consequence the previous design explicitly ruled out:

```
  v6 said:  a page of zero rows WITH a cursor is the non-progressing stall,
            and is forbidden.
  NOW:      a page that examined 500 candidates, matched none, and hands back
            a cursor positioned past all 500 is PROGRESS, not a stall —
            and forbidding it is what makes the scan unbounded.
```

Distinguishing "made no progress" from "made progress and found nothing" is
the heart of this slice, and it is a contract change to a surface that shipped
two days ago.

## What I want attacked

1. **Is the examination budget the right mechanism**, and does re-permitting
   an empty-page-with-cursor genuinely differ from the stall v6 forbade — or
   have I talked myself into the thing that was already refused?
2. **Does the cursor need to carry the filter?** A caller that resumes a
   cursor under a *different* filter gets a traversal whose meaning changed
   mid-flight. Refuse it (the cursor encodes a filter fingerprint), or permit
   it and document that a cursor names a position and nothing else?
3. **Case-insensitive contains, on what?** Unicode case folding is
   locale-sensitive and full folding can change length. Simple ASCII
   lowercasing is predictable and wrong for non-ASCII tasks; full folding is
   right and has edge cases. Which, and what does the contract say?
4. **Is filtering by `id` even coherent** when `status` takes an id directly —
   or is it a convenience worth having so one tool answers every shape of the
   question?
5. **Does the filter belong in the tool at all**, given a caller can filter
   the rows it already gets? My position: yes, because the cost being avoided
   is the transfer and the model's attention, not the caller's loop — but that
   is the argument to break if it is breakable.

## v2 — after round 1 (no-build, and it found the thing I missed entirely)

**A damaged record has no answer to a filter, and I had no case for that.**
When a task, state, backend or workspace cannot be read, membership is not
false — it is UNKNOWN. Discarding the row could hide the very dispatch
somebody is recovering; returning it as an ordinary match claims something
cowork never established. This is the repo's oldest invariant — cowork never
states what it has not established — and filtering walked straight past it.

**So the evaluator is three-valued, and the row says so:**

```
  any predicate KNOWN FALSE          → excluded
  every predicate TRUE               → included, an ordinary row
  no false, at least one UNKNOWN     → included, tagged
                                       filter-membership: unknown
```

A caller hunting lost work sees the candidate AND sees that cowork could not
confirm it matches. Neither silence nor a false claim.

**The examination budget survives — but progress must be OBSERVABLE.** The
reviewer accepts that an empty page with a cursor differs from v6's forbidden
stall only when it is provable: at least one candidate crossed, the cursor
strictly after it, and a finite unchanged traversal that terminates. So the
page carries an **`examined`** count. Without it the distinction is words; with
it a caller can see the scan advancing through work that matched nothing.

**The cursor binds to a canonical filter fingerprint.** Resuming a position
under a different filter silently skips earlier matches — the traversal's
meaning changes mid-flight and nothing says so. A fingerprint mismatch is
`cursorInvalid`, by the name the tool already refuses with.

**Operators are frozen per field**, no clever inference:

```
  id         exact
  state      exact, from a CLOSED vocabulary
  backend    exact, from an OPEN one
  task       canonical caseless CONTAINS
  workspace  exact, with explicit null semantics for "none applied"
```

**A `state` typo is refused; an unknown `backend` is NOT** — and the reviewer
is right in a way I would have got wrong. `state` is a closed enum, so
`runing` is a question cowork cannot answer and ADR 016 clause 4 obliges a
refusal. But `list` covers the WHOLE ROOT, including records written by a
cowork running a different config: a backend absent from today's snapshot is
ordinary history, and refusing it would make retired backends' work
permanently unfindable. Enumerable is not the same as closed.

**Case folding is a pinned, locale-independent canonical profile** — full
Unicode case folding plus normalisation, not ASCII lowercasing (wrong for
every non-ASCII task) and not the machine's locale (the same filter would
mean different things on two hosts).

**Filter inputs are bounded twice** — raw bytes in, and post-transformation
bytes after folding and normalisation, because folding can change length. A
count of candidates alone does not bound the work.

## v3 — after round 2 (no-build: I over-generalised the folding)

**Only the TASK predicate is transformed. Everything else is exact.** v2 said
"fingerprint after folding and normalisation" as though it applied to the
whole filter, and that is a bug I wrote: folding `backend: "Claude"` and
`backend: "claude"` to one fingerprint lets a cursor minted under one resume
under the other and silently skip valid earlier matches. Backend, workspace,
id and state are EXACT comparisons and their fingerprint input is their exact
bytes.

**The filter is one typed value, used identically three times** — validated,
evaluated, fingerprinted. Not a dictionary re-read at each site, because three
readings of the same arguments is three chances to disagree:

```
  Filter { id?, state?, backend?, task?, workspace: .any | .none | .exact(p) }
      │
      ├─ validate    closed vocabularies, bounds, the empty-task refusal
      ├─ evaluate    three-valued, per candidate
      └─ fingerprint typed, LENGTH-DELIMITED canonical encoding
```

The fingerprint carries field tags, operator tags, the absent/null/value
distinction, and the matching-profile version — a fixed field order alone
cannot tell an absent field from an empty one, or one field's value ending
from the next beginning.

**`advanced-this-page`, not `examined`.** Round 2 is right and the difference
is not cosmetic: a candidate can be decoded and evaluated and still sit BEFORE
the cursor, because its matching row did not fit the remaining output budget.
Only candidates the cursor actually crossed prove progress, and a count that
included the others would assert progress that had not happened.

**An unknown row is progress only once it is APPENDED** — never counted or
crossed before that. This is what makes an all-damaged root degenerate safely
into the unfiltered case rather than into a fight between two budgets.

**The unknown flag names its fields**: `filter-unknown-fields: task,workspace`,
from a bounded set. A row where the task could not be read but the state
matched is a different answer from one where nothing could be read, and the
damage code alone does not carry that mapping.

**`workspace: null` means only records with an ESTABLISHED absent workspace**;
an omitted key means no workspace restriction at all. The hazard the reviewer
names — a Swift `String?` collapsing "missing" into "explicitly null" — is
real, and the discrimination already exists in this codebase and is proven:
`main.swift:262-268` matches `.null?` for present-and-null and falls through
to `default` for absent, refusing rather than reading absence as the widest
grant. The filter uses that same shape.

**An empty task filter is refused, not honoured.** `contains("")` matches
everything, so an empty string would silently mean "no filter" — precisely the
silent degradation ADR 016 clause 4 forbids, wearing the costume of a
successful call.

## Still open, and named rather than closed

**Whole-root enumeration and sorting happen BEFORE the examination budget can
apply.** `identifiers()` lists every directory and the walk sorts them, and
only then does the scan begin. The examination budget bounds decoding, not
enumeration. This predates filtering — it is the shape of the stateless keyset
walk — but a filter is the first feature that makes the cost visible, so it is
recorded here rather than left for somebody to rediscover.

## v4 — BUILDABLE (round 3, three rounds, no remaining blocker)

Four closings, then the design is frozen:

**The examination budget's scope is stated, not implied.** It bounds DECODING
AND EVALUATION — not directory enumeration, not sorting, not memory, not total
traversal work. Naming the enumeration debt is sufficient for this slice
because the cost is pre-existing and unchanged by filtering; closing it means
a durable index, which is its own deliverable and not this one.

**The matching profile is named by algorithm AND Unicode data version.** A
hash of the whole tables is unnecessary as long as a test fails mechanically
when the data moves without the profile version moving with it — the same
drift signal the escaping slice's exhaustive predicate test already provides.

**`id` is always decidable, as a tested evaluator invariant** — it comes from
the directory name, validated before a candidate exists — and NOT as a broad
public promise. An invariant with a test behind it survives; a promise in
prose rots.

**`error:` and `filter-membership: unknown` are coherent together, and the
combination is the useful one.** The first describes damage to the record; the
second describes what that damage meant for THIS query; `filter-unknown-fields`
is the connection between them. A damaged row under a filter says: this record
is broken, here is what broke, and here is which of your questions it could
not answer.

The round-3 report carries the definitive **70-item red matrix** — typed
parsing, exact comparison semantics, canonical fingerprints, Unicode matching,
three-valued evaluation, every budget interaction, observable cursor progress,
damaged rows, historical backends, weak consistency, the enumeration debt, and
real MCP-wire journeys. The red station is audited against it by number.
