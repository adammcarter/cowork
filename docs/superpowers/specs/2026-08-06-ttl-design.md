# TTL — lazy age purging of sealed transcripts

**This section is the whole contract.** Two review rounds are recorded in
`ttl-design-history.md`, which is non-normative: where it disagrees with this
file, this file is right. The previous draft kept its history inline and ended
up holding two live contracts that contradicted each other — the first thing
round 2 found.

---

## What it does

A sealed transcript becomes **eligible for deletion** once the machine's clock
says `ttl_seconds` have passed since it was sealed. Eligible generations are
deleted by the next sweep that runs.

**Only the transcript.** The dispatch record, its task text and its verdict
survive for ever. **This is not data minimisation and must never be described as
such.**

## What it does NOT promise

**Best effort, on the machine's own clock.** A badly wrong clock can delete a
recent transcript, and cowork cannot detect it. A clock 91 days slow at seal, or
fast at sweep, is indistinguishable from a correct one.

**No deletion deadline.** Nothing guarantees a sweep will ever run. Sweeps
happen when work happens — at seal, and at startup — so a root nobody touches
never expires. There is a manual sweep as an escape hatch; it is not automatic
liveness. Config help and status say this in those words.

Both were promised in the first draft and neither is keepable. Trusted elapsed
time would fix the first, and cowork has no source of it: a stored observation
from an untrusted clock, compared against another observation from the same
untrusted clock, is not evidence. The seal counter orders generations but
**ordering is not duration**.

## The persisted fact

`sealed_at_unix_seconds: UInt64`, at manifest **version 3**.

- **`version == 3`** may be TTL-evaluated.
- **`version < 3`** is legacy: no time was recorded, so there is no age, so it
  is never deleted by TTL.
- **`version > 3`, missing, or unparseable** is **retained**, surfaced as
  `unsupported_manifest_version`, and counted in reporting. A sweeper must never
  delete a manifest whose timestamp semantics it cannot establish — a future
  schema could mean something else entirely by that field.

Structural validity and sweep eligibility are separate. A structurally valid
time outside the credible window commits, and is then skipped and reported —
`skipped_future` or `skipped_pre_floor`. The floor is the first instant a
version-3 writer could have committed the field.

## The sweep — two phases under one claim

One `sweep_now` sampled once per sweep and used for every generation, so a clock
that moves mid-sweep cannot make two generations disagree about what "now" was.

**Two phases, not one plan.** A static plan cannot both delete once and stay
minimally destructive after a TTL deletion fails — it must either leave the root
over quota or over-delete:

```
  1  inventory and classify every generation
  2  select and execute TTL
  3  REBUILD the survivor set and total from CONFIRMED results
  4  select and execute quota against those survivors, only if still over
```

Each generation receives at most one successful deletion action, and quota
deletes the minimum required confirmed survivors.

**The working total is derived afresh from the physical inventory on every
sweep**, never carried forward. That is the crash answer: a kill between unlink
and accounting cannot leave absent bytes charged, because nothing is charged
across sweeps in the first place.

Eligible generations are **attempted by each applicable sweep until confirmed
absent** — not "deleted by the next sweep", which a permitted `delete_failed`
outcome already contradicts.

`last_successful_sweep` advances only on a complete inventory and
classification, with no unreported read or accounting error, and every selected
deletion confirmed absent. A partial run is `completed_with_failures` and
advances nothing.

## The authority

Retention policy is a **versioned root record, atomically persisted** under the
same claim.

**Every authority value carries a durable policy epoch.** Enabling or
shortening writes and fsyncs the new record, installs it atomically, fsyncs the
directory, re-reads and verifies the epoch — and only then may a sweep delete
under it. Every sweep receipt records the epoch it acted under, so after a crash
no deletion exists that the durable effective epoch cannot justify.

On an initialised root, a missing, malformed or unknown-version authority
**fails closed for writes as well as deletion**: transcript-producing mutations
are refused until an explicit repair or adoption succeeds. Reads and status
continue. Disabling deletion while still allowing writes would let a process
mutate a root whose retention semantics it cannot establish.

It is never recreated from local defaults — that would let a fresh install
silently become the deletion authority over someone else's output. Adopting an
existing root is an explicit operation with its own transition.

A requested policy differing from the effective root policy is refused; changing
it is an explicit operation. **Shortening retention requires acknowledgement and
a preview of the generations and bytes it makes immediately eligible.**

Status reports both requested and effective policy.

## Old writers cannot be fenced — spiked, and they cannot

A pre-v3 writer sealing into a TTL-enabled root manufactures a new permanent
exemption every time. The obvious fix is a root compatibility floor that makes
such a writer fail before committing output.

**It cannot be built, and the spike says why.** There is exactly one root-level
coordination point every sealer must pass — the `.output.claim` lock. A floor
can live beside it, and a writer that knows to read it can refuse itself. But a
writer that predates the floor **does not know to look**: it takes the claim and
seals, exactly as it always did. A fence only stops writers built after the
fence, which are the writers that were never the problem.

So the fence becomes a **precondition on activation**, not a report:

**TTL cannot be enabled on a root that legacy writers can still reach.**
Activation is refused, and says why. "Enabled but unenforceable" is not an
allowed state — activating a deletion policy while something is actively
manufacturing files that policy can never delete is a promise being broken at
the moment it is made.

Reporting a blocked activation is honest. Activating anyway and reporting the
shortfall is not, and that was my compromise in the previous draft. It was
wrong.

## Reporting never claims compliance

It reports the effective policy, the last attempted and last successful sweep,
the sweep's clock sample, and counts and bytes **by outcome**:

```
  deleted_by_ttl        skipped_future
  deleted_by_quota      skipped_pre_floor
  legacy_exempt         unsupported_manifest_version
  delete_failed         quarantined_invalid
```

A zero `legacy_exempt` must not collapse those categories into "compliant".

## Configuration

`ttl_seconds`, unsigned integer, unit in the name. **Disabled is a separate
representation, never zero.** Negative, fractional, exponent-notation,
out-of-range, duplicate-key and trailing-junk values are refused — never
silently rounded to something shorter. "Older than" is strict, and subtraction
is checked only after proving `now >= sealed_at`.

## Open

- **Liveness is lazy by choice.** A resident process that never seals again and
  never restarts retains for ever. Named here rather than hidden behind a
  timer nobody asked for.
