# Adversarial review round 5 — the five-milestone plan

**Verdict: NO-BUILD as specified.** One blocker, six supporting findings, and a long list of things
now confirmed sound. The single thing that must change first is named explicitly.

## The blocker

**F1 · A record cannot attest to the durability of its own installation — High.**

The plan said `Stored` gains a `persistence` field so any reader can tell `committed` from
`installedButNotFlushed`. That is not implementable, and the reason is a clean contradiction rather
than an implementation detail: **the bytes are chosen before the result exists.** The install order
encodes the record, flushes the staged file, renames, and only *then* learns whether the directory
flush succeeded.

- encode `committed` → a fresh reader sees `committed` when the flush failed;
- encode `uncertain` → a fresh reader sees `uncertain` when the flush succeeded;
- rewrite afterwards to correct it → that rewrite has the same unanswered question about *its* flush.

**The fix, and the asymmetry that makes it right:** an external pessimistic marker.

1. install the record carrying `persistence: uncertain`;
2. flush the record file and the dispatch directory;
3. **only then** write a generation-specific `committed` marker in a separate metadata directory, and
   flush the marker and its directory;
4. a reader treats a matching marker as committed; no marker means uncertain.

Failing to write the marker produces **false uncertainty, never a false claim of commitment**. That is
the only direction the error is allowed to point.

## The rest

**F2 · A live pre-M1 process bypasses the new lock — High.** Code already loaded in another stdio
server does not start cooperating because the binary on disk changed. Process A on the old build
commits without taking the advisory lock while B takes it — two endings again. Same for M3: a legacy
live record has no epoch lease, so "no epoch" must not be read as "dead owner". Needs a **quiescent
upgrade** and a **mixed-version test using the current binary as A**.

**F3 · Startup-only recovery is insufficient, and lock order matters — High.** If A dies *after* B's
startup scan, B never looks again: `status` shows `running` forever and `wait` never settles. Also a
real deadlock: B holding the dispatch lock while waiting for A's lease, as A holds the lease and waits
for the dispatch lock. **Global order is epoch lease → dispatch lock, never the reverse**, the foreign
lease is attempted **non-blockingly**, and it is *held through* reconciliation — acquisition is the
liveness proof, not a probe-then-release.

**F4 · Terminal-but-unsettled records strand `wait` forever — High.** I made `wait` resume on
settlement without defining settlement *failure*. If `settleEvidence` returns `.notCommitted`, or the
owner dies before settling, the record is terminal with `containment: pending` and no waiter ever
resumes. Settlement needs its own state machine — `pending` / `complete` / `persistenceUncertain` /
`persistenceFault` — and recovery must scan terminal-but-unsettled records too.

**F5 · `flock` and `F_SETLKW` are not interchangeable — Medium.** POSIX record locks are
*process*-associated, so two store instances in one process would not exclude each other. And a lock
on a file that gets replaced leaves A holding the old inode while B locks a new one at the same path.
Specify: a process-global keyed mutex per `(root, dispatchID)`, one advisory API used consistently, a
**permanent separate `record.lock` inode** never truncated or unlinked, `O_CREAT|O_RDWR|O_CLOEXEC`,
fail closed, retry `EINTR`, and descriptors that cannot be inherited by workers.

**F6 · "Dark" must mean unconstructed, not merely unrouted — Medium.** Leases and startup
reconciliation are side effects of *construction*, not of handler routing. If M4 builds the dark graph
from the production composition root it will acquire a lease and reconcile records before M5 routes
anything. Dark means instantiated only in tests, against temporary roots — and the public façade is
built dark too, so M5 changes one dependency-selection point.

**F7 · The two-process lock test passes with no lock — Medium.** Starting two claimants
"simultaneously" proves nothing; the scheduler may simply let A finish first. Needs IPC barriers and a
**positive** assertion of exclusion, plus a deliberately unlocked double proving both processes reach
the read barrier and both would win.

## Confirmed sound

- the per-dispatch advisory lock shape, for *cooperating* processes;
- the lock file needs no outer creation lock at a permanent path;
- `replaceItemAt` does not disturb a lock held on a sibling `record.lock` — but would on `record.json`;
- a `status` read need not take the exclusive lock; atomic replacement gives it a whole record either
  way, and recovery re-reads under the lock before writing;
- the ownership lease closes false takeover: **successful acquisition *is* the liveness fact**;
- a worker surviving owner loss while the record becomes `cancelled` is **not** an untruth, given
  `containment: unchecked` and `sawEOF: unknown`;
- "installed authorises termination" is the correct process-control choice;
- the weaker launch contract is sound;
- build-dark-then-activate is the correct decomposition.

## Carried as known risk

The lock reasoning assumes a local filesystem with ordinary macOS advisory-lock and `fsync`
behaviour. A record root on a network mount needs its own test or an explicit refusal.
