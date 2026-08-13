# The seven workspace fences, and what a wider sweep found behind them

**2026-08-12.** Companion to `acceptance-matrix-survivor-repairs.md`, which
ended by naming `dispatch.workspace` as the single most useful next action:
seven survivors in three files, all of them fences, and one of them said a
caller may be handed cowork's own root. This document is what happened when
those seven were repaired and the sweep was then pushed further into grants,
provisioning and reclaim.

Everything below was produced by running something in this session, serially, on
one worktree. Nothing is carried over.

---

## 1 · The seven

All seven now redden under **the exact mutation from the evidence file**.

```
  planted 7   caught 7   survived 0   inconclusive 0
```

Per-mutation records: `docs/evidence/workspace-survivor-repairs-2026-08-12.json`.

| id | Row | The red that now fires |
|---|---|---|
| `C01` | `dispatch.workspace.cowork_chooses_the_location_and_a_caller_named_path_is_refused` | `a caller grant that resolves inside cowork's own root is refused whole` |
| `C02` | `dispatch.workspace.an_endpoint_refuses_provisioning_before_anything_is_created` | `an endpoint refuses a caller-granted directory by the same name` |
| `C03` | `dispatch.workspace.a_refusal_before_the_worker_starts_leaves_nothing_behind` | `a directory the dispatcher recorded as cowork's own is rolled back next start` |
| `C05` | `dispatch.workspace.a_crash_mid_reclaim_is_finished_on_the_next_start` | `a condemned tree is removed only where its record names that tree` |
| `C06` | `dispatch.workspace.reclaiming_detaches_before_it_deletes` | `a resumed reclaim deletes only where the record already there is its own` |
| `C07` | `dispatch.workspace.a_crash_mid_reclaim_is_finished_on_the_next_start` | `a stranded tree is judged against its own record, not a prefix-sharing one` |
| `C12` | `dispatch.workspace.a_refusal_before_the_worker_starts_leaves_nothing_behind` | `the never-spawned pass rolls back a directory and never a file` |

### The worst one, and why nothing saw it

`C01` deletes the exact-match half of `grant == root || grant.hasPrefix(root + "/")`,
which **hands a caller cowork's own workspace root** — the directory cowork
provisions inside and reclaims inside.

There WAS a test of that fence, at
`Tests/CoworkKitTests/WorkspaceTeardownDeclarationTests.swift:242`. It failed to
help for two independent reasons, and the second is the more useful one:

- it stages a true CHILD of the root and never the root itself, so the
  exact-match half was never the clause that answered; and
- **it is in a suite the gate never runs for this row.** `journeys.tsv` resolves
  this row to `CoworkChoosesTheProvisionedLocationJourney`, and that journey
  contained no test of the fence at all. A test can be correct, current, and
  entirely outside the verifier its row is graded by.

The repair exercises the boundary rather than a point on one side of it: the
root itself, a child, the two namespaces the reclaim protocol owns, the root
through a symlink, the root through a dot segment — and, admitted, a directory
whose path *begins with* the root's path and is not under it. That last arm is
what stops the fence being repaired as `hasPrefix(root)`, and it drives a real
worker into the sibling directory rather than merely observing the absence of a
refusal.

### No equivalent mutants — but C12 is worth reading carefully

None of the seven was unreachable. `C12` needs a sentence, because it is close
to the line and the honest description is not the flattering one.

`C12` drops the `isDirectory` check in the never-spawned startup pass. It is
reachable — a regular file at a recorded workspace path takes the mutant into
the rollback — but **the difference cannot be seen through the built binary.**
The file is detached into `quarantine/`, found not to be a directory, and
renamed straight back byte for byte, and `Sources/Cowork/main.swift:1493`
discards the pass's outcome list with `_ =`. So the filesystem afterwards is
identical either way.

The rule is observable in exactly one place: the `[Reclamation]` the pass
returns. That is where the arm asserts, in-process, from the journey suite that
grades the row. Every other arm in that suite drives the real binary; here the
real binary is structurally blind to the difference, and saying so is better
than staging something that looks end-to-end and proves nothing.

**That blindness is a finding in its own right, and it is not fixed here.** A
mismatch during crash recovery — cowork declining to roll back a path because
something unexpected occupies it — is currently invisible to an operator. ADR
001 clause 7 says nobody looked is not nothing; this pass looks and then says
nothing. It is listed below as work, not silently absorbed.

### The shapes these seven shared

Four of them, and they are worth more than the seven fixes:

- **The verifier the gate runs is not the suite the test is in.** `C01`. Before
  writing a row's test, resolve its verifier in `journeys.tsv` and put the test
  where the gate will actually find it.
- **The guard's first clause answered, so the second was never exercised.**
  `C05`. The one staged reclaiming tree had *no* condemnation record, so
  `readCondemnationRecord` returning nil is what refused; the leaf comparison
  behind it could be deleted with nothing noticing. The repair stages a record
  that exists, carries the tree's real identity, and names the wrong leaf.
- **The union was narrowed to the one branch the row's prose named.** `C02`. The
  gate is `guard case .unconfined`; the row promised only the `"provisioned"`
  branch, so a mutant refusing exactly `provisioned` satisfied the row as
  written while admitting a caller-granted directory a model can do nothing
  with. **The row was the defect.** It has been widened, and the fix belongs in
  the matrix as much as in the test.
- **An equality was never distinguished from a presence check.** `C06`. Nothing
  staged a pre-existing condemnation record at all, so `existing == record` and
  `return true` were indistinguishable. The repair needs the arm where the
  record matches *exactly* as much as the ones where it does not — without it
  the rule would be satisfied by refusing whenever any record exists.

One further fact came out of repairing `C06` and is not in any promise text:
once `ensureCondemnation` returns true, `sweep()` renames into `reclaiming/` and
calls `deleteCondemned` **directly**, so the `condemnation.leaf == name` check
that `C05` guards never runs on a tree condemned within the same pass. For that
path, `ensureCondemnation`'s equality is the only gate on the leaf. `C06` is
therefore more load-bearing than its own doc comment suggests.

---

## 2 · Fifteen more, around grants, provisioning and reclaim

```
  planted 15   caught 4   survived 11   inconclusive 0
```

**26.7% caught.** Records: `docs/evidence/mutation-sweep-workspace-2026-08-12.json`.

### Read this rate correctly

This sample is deliberately biased, exactly as the widened sweep's was, and
quoting 73% as "the workspace area is 73% hollow" would be the same error this
whole exercise exists to correct. The fifteen were aimed at boundaries,
orderings, equality gates and branches suspected of having no fixture at all.
The honest sentence is:

> **Around workspace grants, provisioning and reclaim, an adversary who knows
> where to aim still finds a survivor three times in four — and that is now
> measured rather than suspected.**

### What was caught

| id | The rule |
|---|---|
| `W03` | The provision record carries the directory's identity before the caller is told where it is |
| `W06` | A stranded tree whose identity disagrees with its provision record is repaired, never deleted |
| `W09` | A condemned directory is removed AS a directory, and removal is reported only when the tree is gone |
| `W12` | `O_DIRECTORY` is the not-a-directory check: a caller granting a FILE is refused |

### What survived, grouped by what it means

**Permissions are entirely unproved.** `W01` (a provisioned leaf name may not
carry a separator or a NUL) and `W02` (`mkdirat` mode `0o700` → `0o777`) both
survived. Nothing anywhere asserts the mode of a provisioned directory, so
cowork could hand every worker a world-writable tree and the matrix would not
notice. `W01` is the `C04` the previous write-up named in prose and never ran;
it is now measured, and it survived.

**Three identity gates inside the reclaim protocol are undefended.** `W04` (the
record and the grant must agree before anything is detached), `W05` (a directory
whose identity changed since provisioning is repaired, never deleted, on the
`reclaim()` path) and `W07` (the last check before the recursive delete
re-reads which directory it is holding). The equivalent gate on the `sweep()`
path IS defended — `W06` was caught — so this is not a total blind spot; it is
one route tested and its twin not.

**The mount-boundary fence is untested.** `W08`. Deleting the preflight's device
check survived, and no fixture in this repo mounts anything. Testing it honestly
needs a real disk image; it is listed as work rather than waved at.

**`W10` is the one that surprised me.** I predicted it would be caught. The
`canonicalPath` helper resolves symlinks on both operands, and its own doc
comment records this as a MEASURED bug that leaked directories under a
canonically-spelled records root. Removing the resolution survived every row.
The defence is real, the history is real, and nothing tests it.

**Two teardown rules have no arm.** `W14` (a hook that legitimately removed the
directory is reported in the neutral word, never the reclaim protocol's refusal
vocabulary) and `W15` (`{workspace}` is substituted whole-element, so an
argument merely *containing* the token is passed through unchanged). `W15` is
the injection-shaped one.

**`W11` is the second-lock shape again.** The resolver's own absolute-path fence
survived because the transport gate above it refuses a relative path first, so
no relative grant ever reaches the resolver. The lock exists for a route that
skips the first, and a test that can only arrive through the first says nothing
about it. This is the same shape as `ChildEnvironment.built` in the previous
round.

**`W13`**: a provisioned directory whose own grant fails to resolve is rolled
back. No fixture makes resolution fail on a directory cowork has just made.

### Calibration

Each candidate carried a prediction written down before anything ran. **13 of 15
held.** The two misses: `W12` was predicted to survive and was caught — the
harmless direction — and `W10` was predicted caught and survived, which is the
direction that matters, and is the reason predictions are not a substitute for
planting.

---

## 3 · How this was measured

`scripts/mutate.py`, serially, one plant in the tree at a time. Its hardcoded
`REPO` is now `MUT_REPO`-overridable: it pointed at the worktree the harness was
written in, and a sweep run from anywhere else would have measured a different
tree while every number still looked plausible.

**A red is credited only when the run NAMES a failing test.** Under parallel load
this suite has stalled a test for six to fourteen seconds, and a stall failure is
indistinguishable from a caught mutation by exit code alone — the direction that
manufactures a **false CAUGHT**. Across all 22 mutations here: **0 inconclusive**.

That six-to-fourteen seconds was recorded here as DESCHEDULING, and it is not.
The suite is blocking on the device: every record generation flushes with
`F_FULLFSYNC` four times (`FileSystemDispatchRecords.swift:771-813`, `flush()`
at `:852-858`), which on macOS empties the whole drive's write cache and waits
for the hardware to acknowledge it — so concurrent callers queue AT THE DEVICE
rather than proceeding side by side, at sixteen to twenty whole-device barriers
per dispatch journey. A thread parked in `fcntl(F_FULLFSYNC)` and one that lost
its core look identical from outside, which is how the misreading survived two
rounds of work. It matters because it decides the repair: descheduling says wait
longer, and a device barrier says stop measuring wall time at all, because the
clock is timing the machine's queue depth rather than anything under test.

Every mutation: green control before, green control after, `git checkout` of the
one file, `git status --porcelain -- Sources/` clean afterwards, canary
`/tmp/cowork-must-not-exist` asserted absent on both sides.

The three test files were written by three planners dispatched one at a time,
never in parallel, for the same starvation reason. Their claims were not taken
on trust: every mutation above was re-planted and re-run by the orchestrator
from the evidence file after they had finished.

### The suites, after all of it

```
  CoworkTests      786 tests in 217 suites    0 issues
  CoworkKitTests   713 tests in  81 suites    1 issue
```

Up from 776 in `CoworkTests`. The one issue is the deliberate `unimplemented()`
— *keeps a dispatch alive after its caller exits* — which stays.

---

## 4 · What a user can now trust that they could not

- **A caller cannot be handed cowork's own workspace root.** The root itself,
  anything under it, and both a symlink and a dot-segment spelling of it are
  refused before the directory is opened — and a directory that merely shares
  the root's name prefix still works, so the fence did not get fixed into an
  over-broad one.
- **A model dispatch refuses every workspace grant, not just `"provisioned"`.**
  A caller-granted directory to an endpoint would previously have been silently
  dropped, with the record saying `workspace: null`.
- **A durable record's `provisioned` flag is worth its status, and the thing it
  authorises is driven end to end** — a directory the dispatcher recorded as
  cowork's own, stranded by a rollback that could not detach it, is gone after
  the next start.
- **Three deletion authorities now have to be right rather than merely
  present**: a condemnation record must NAME the tree it authorises, a
  pre-existing one must BE the same authority, and a stranded tree is judged
  against its own provision record rather than a prefix-sharing neighbour.

Still not to be trusted, in the order I would fix them:

1. **The three reclaim-path identity gates** (`W04`, `W05`, `W07`). Same class
   as what was just repaired, one route over.
2. **Directory permissions** (`W02`) and **the leaf-name fence** (`W01`).
   Cheap to test, security-shaped, entirely unproved.
3. **`{workspace}` substitution** (`W15`) — injection-shaped.
4. **`canonicalPath`'s symlink resolution** (`W10`) — a known historical bug
   with no test.
5. **The never-spawned pass's silence.** Its outcomes are discarded at the
   composition root, so crash recovery declining to act is invisible.
6. **The mount-boundary fence** (`W08`), which needs a real volume to test.
