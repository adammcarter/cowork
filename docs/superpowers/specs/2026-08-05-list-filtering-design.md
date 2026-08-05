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
