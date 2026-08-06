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

---

# v2 — the promise was not keepable, so the promise changed

Round 1 returned NO-BUILD and broke the governing rule directly. **A clock 91
days slow when sealing — or 91 days fast when sweeping — passes both
"impossible" checks and deletes a fresh transcript as expired.** My two windows
catch only wild values; a moderately wrong clock is undetectable.

And the fix I was reaching for does not work either, which the review said
before I could try it: the seal counter can detect some non-monotonic
observations, **but it cannot establish elapsed age.** Ordering is not duration.
Knowing A sealed before B says nothing about whether ninety days passed.

Two honest options existed — find trusted elapsed time, which cowork cannot
have, or weaken the promise. **The user chose to weaken the promise.**

## What TTL now claims, and what it does not

**Best-effort wall-clock retention.** A transcript becomes eligible for deletion
once the machine's clock says ninety days have passed.

**It is NOT a guarantee against early deletion.** A badly wrong clock can delete
a recent transcript, and cowork cannot detect that. This is stated, not implied,
because the alternative is a promise the code cannot keep.

The `never delete early` rule is withdrawn. What survives of it is narrower and
true: an **absent or unreadable** time is never aged out, because there is no
age to compare.

## The seven other findings

- **A seal-only sweep has no liveness.** So the contract is "eligible for
  deletion on the next successful sweep after ninety days", never "deleted at
  ninety days" — and the sweep runs at startup as well as at seal, so a resident
  process that stops dispatching still expires on its next start.
- **Absence must be read through the version, not through optionality.** For
  `version < 3` an absent time is history; for `version >= 3` the field must be
  present and valid before the seal commits. A malformed current-version
  manifest is quarantined and surfaced, never silently reclassified as legacy.
  And **the count and bytes of TTL-exempt generations are reported**, so a
  configured TTL is never mistaken for full compliance.
- **A shared root gets one retention authority.** The policy is persisted
  root-scoped under the same claim; a second writer with a shorter TTL cannot
  become an unannounced deletion authority over someone else's output.
- **TTL runs before quota, once.** Validate and select TTL victims, subtract
  their bytes, then apply quota only to the survivors and only if still over.
  One deduplicated plan, each generation deleted at most once, accounting
  updated once — otherwise the two rules over-delete between them.
- **"Impossible" means skip this sweep, not permanently disproved.** Cowork
  observed a value it could not use; it did not establish that the value is
  false. The floor is the first instant a version-3 writer could have committed
  the field.
- **One canonical unit, in the field name**: `ttl_seconds`, unsigned integer.
  Disabled is represented separately rather than overloaded onto zero. Negative,
  fractional, out-of-range and trailing-junk values are refused rather than
  falling back to something shorter. "Older than" is strict, and subtraction is
  checked only after proving `now >= sealedAt`.
- **The record still survives its transcript for ever**, so this is not data
  minimisation and must not be described as such. It deletes transcripts. The
  task text and the outcome remain.
