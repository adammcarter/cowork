# Purge — a disk budget that finally means something

## The frame

**Quota only.** Nothing else deletes anything: no age rule that could disagree
with the quota about why something vanished, and no `purge` tool that would make
losing evidence a deliberate act. `sealed_bytes_total` is already parsed,
validated and refused at load if malformed — and nothing enforces it, so sealed
generations accumulate for ever. This slice is the enforcement.

**Only the output bytes die. The dispatch record lives.** What a dispatch was,
when it ran, which backend, and how it ended survive for ever; only the
transcript goes. `list` and `status` keep working, and `output` already knows how
to say the generation is gone:

```
  state: purged
  reason: generation_deleted
```

The reader half exists. This slice builds the thing that produces it.

## What the spike measured, and it settles two designs

An 8.6 MB generation, a reader holding it open mid-page, then `unlink`:

```
  directory entry gone?            True
  reader still reading it?         8,599,936 more bytes came back
  disk freed by the unlink:       -4,096 bytes      ← NOTHING
  disk freed after reader closed:  8,581,120 bytes
```

Two things follow, and neither is a judgement call:

**1 · Deletion is not deletion while a reader holds the file.** The directory
entry vanished and the caller read the whole generation to the end anyway. So
purge cannot report a generation deleted and mean it, and a page that began
before the unlink cannot be assumed to have failed.

**2 · Unlink frees nothing while a reader holds the file.** The quota releases
`0` bytes at unlink and the full 8.58 MB only when the last descriptor closes.
A ledger that credits itself on unlink would admit new capture the disk cannot
hold — the exact overstatement round 3 predicted, now measured here.

So **the deletion point and the accounting point are different moments**, and a
design with one "purged" event has already lost.

## The shape this forces

```
  OVER QUOTA
     │
     ├─ choose the oldest sealed generations
     │
     ├─ TOMBSTONE first     no new reader may open it
     │                      existing readers finish
     │                      `output` says generation_deleted
     │
     ├─ unlink              directory entry goes
     │
     └─ RELEASE THE QUOTA only when the last descriptor
        closes — not at unlink, because the disk is
        not free yet and the ledger must not lie
```

Purge stops new readers, waits out the ones already reading, and credits itself
only when the space is genuinely back.

## What I expect to be wrong

- **"Wait for the last reader" is unbounded.** A caller that opens a page and
  never closes it pins a generation and its quota for ever. There has to be a
  bounded lease, and then a policy for what happens when it expires while a
  descriptor is still open.
- **The record must survive its own bytes.** A record now outlives its
  generation, so every reader of a record has to cope with a generation
  reference that resolves to nothing — and the difference between *purged* and
  *never captured* and *lost to a crash* must stay three different answers.
- **Choosing "the oldest" needs a clock cowork trusts.** Sealed-at time is on
  the record, and a record whose time is nonsense must not become immortal or be
  deleted first.
- **Two cowork processes share a records root.** Both may notice the quota at
  once. Without a cross-process claim, two purges select overlapping generations
  and each credits itself for the same freed bytes.
- **Purge must not delete the generation a reader is mid-page through and then
  report the page complete.** The page has to end honestly, and the cursor names
  its generation precisely so it can.

---

# v2 — red found two things, and both were verified before acting

Station 5 wrote its tests against v1 and reported two facts about the shipped
code. I checked each myself rather than taking them on trust.

## There is no clock. "The oldest" has nothing to sort by.

```
  rg 'Date|timeIntervalSince|ISO8601|Timestamp|sealedAt|createdAt'
     Sources/CoworkKit/                    → nothing
```

No persisted time anywhere in the target. The only clock is `ContinuousClock`,
used for in-process deadlines and never written down. `DispatchID` is a random
v4 UUID, so it carries no ordering either, and the generation manifest holds
version, dispatch, generation and two extents — no time.

**So v1's selection rule had no input.** "Choose the oldest sealed generations"
was a sentence about a fact cowork does not have.

**Cowork records its own seal ordering: a monotonic sequence in the manifest,
assigned when a generation is sealed.** Not a wall clock — a counter cowork
owns. That is the honest fix, and it dissolves hazard 3 entirely rather than
answering it: there is no stamp to distrust, no skew to reason about, no
hand-edited time to classify as nonsense, and a restored backup carries its own
ordering with it.

## The reader-lease subsystem is unnecessary. Cowork has no readers to lease.

`OutputGeneration` opens a `FileHandle` and closes it in a `defer` within the
same call — twice, both scoped. `OutputCursor` is an opaque token carrying a
`position`, not a handle. **No descriptor cowork owns outlives a single
`output` call.**

So the spike's scenario — a reader mid-page while purge unlinks — cannot happen
to a cowork reader. It is real only for a process outside cowork (`less`, a
backup agent, a sync client), and cowork cannot lease, bound or revoke those
anyway.

Everything v1 built to handle it goes: bounded leases, an expiry policy, waiting
for the last descriptor, and the question of what to do when a lease expires
with a descriptor still open.

**What survives is the spike's other half, and it survives untouched.** Unlink
frees nothing while anyone holds the file, and cowork cannot see who does. So
the quota must be measured from **what the filesystem actually reports**, never
from a ledger cowork credits itself at unlink. A ledger would be cowork stating
a fact it has not established — an external reader can hold bytes cowork has
"freed", and only the filesystem knows.

That is a smaller, truer design than v1: no leases, no ledger, a counter cowork
owns for ordering, and the disk itself as the authority on how much room is
left.

## Still open, and still not invented

A single generation larger than the whole ceiling. Refuse the seal, purge
everything and still not fit, or cap per dispatch — three live answers, and
choosing one is a product decision rather than a design detail.
