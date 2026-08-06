# TTL — delete transcripts by age, and never on a clock cowork doubts

## The frame

Store a timestamp when a generation is sealed. Delete transcripts older than
**90 days**, configurable. If the timestamp is impossible, **skip it** — never
act on it. **Transcript only**: the dispatch record and its verdict stay for
ever, exactly as the quota already behaves.

## The governing rule

**A wrong clock may only ever make output live LONGER than asked, never
shorter.** Deleting early because a clock lied is unrecoverable; keeping too
long is a disk problem, and the disk already has a working answer — the quota
shipped this morning. So every ambiguous case resolves towards keeping.

## What the spike found

**No migration is needed, and the pattern is already in the file.** The manifest
carries `sequence: Int?` — added at version 2, where absent means "sealed before
this counter existed", read as a fact about the build rather than as damage.
A sealed-at time is the same shape at version 3.

**And absence lands on the right side of the governing rule by construction.**
A generation with no recorded time has no age, so it is never aged out. Every
generation sealed by an older build is simply immune to TTL — which is the
conservative answer, and it needs no special case to get there.

## What "impossible" means

Two, and only two:

```
  a time in the FUTURE            the clock was wrong when it was written
  a time before cowork v2 existed the record was hand-edited or restored
```

Both are skipped, not deleted, not corrected. Cowork does not guess what the
time should have been.

Note what is deliberately NOT here: clock skew, DST, timezones, and a machine
that slept. None of those produce a time outside those two windows, and treating
them as suspicious would be cowork inventing doubt it has no evidence for.

## Where it runs

The same place the quota does — at seal, under the same root-wide claim. One
sweep, two rules, one lock. TTL is not a schedule, a timer or a daemon; a
records root nobody dispatches into never ages, and that is correct: nothing is
watching it either.

## What I expect to be wrong

- **Sealing is the only trigger.** A quiet machine keeps 90-day-old transcripts
  until the next dispatch. Consistent with the quota, and arguably the wrong
  promise for a rule sold as "not keeping transcripts around".
- **Two deleters, one `output` answer.** Aged out and squeezed out both render
  `purged` / `generation_deleted`. Cheaper to reason about; loses the ability to
  tell a user *why* their bytes went.
- **`90 days` needs a unit that cannot be misread.** Seconds in the config is
  unambiguous and unreadable; a duration string is readable and parseable
  wrongly.
- **The floor constant is a fact about cowork's own history** and will look
  arbitrary to whoever reads it in a year.
