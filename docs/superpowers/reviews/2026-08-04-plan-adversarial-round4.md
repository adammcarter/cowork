# Adversarial review round 4 — the four-milestone plan

**Verdict:** the externally visible cutover really is atomic, but the plan still assumes a single
authority over records that several cowork processes share. Nine findings, eight High.

## What is now settled

- **The in-process transaction mechanism is sound.** A synchronous `(inout Transaction) throws -> T`
  closure cannot `await`; `@Sendable`/`@escaping`/blocking I/O create no suspension; blocks on one
  serial queue do not interleave. Registry re-entrancy across the await is harmless *for a single
  claim*. The defect is that "globally serialised" is not true across instances or processes.
- **Moving linearisation into the store was correct** — it did not merely relocate the re-entrancy.
- **Atomic *activation* is right**, though not one enormous commit (see F3).
- **Decision (a) is sound as process-control ordering** — once an ending is visible after rename,
  commanding termination is more truthful than leaving the worker behind it.
- **`launching` remains the right state model.** Broadening `running` would be less truthful.
- **The M2 seam split is sound** — `ProcessControl` for syscalls, `ProcessEventSource` for delivery.

## Findings

**F1 · The transaction is atomic only inside one store instance — High.** *The one I missed entirely.*
A private serial queue serialises only closures submitted to **that** queue. The stated topology runs
several cowork processes over the same record root, each with its own queue and Registry — so two
servers can read generation `N`, both install `N+1`, and both receive `won`. Atomic rename prevents
torn files, not two successful generation checks. **The existing `NSLock` has exactly the same flaw**,
so this is a live defect in the shipped build, not only in the plan. Fix: a cross-process advisory
lock on a lock file inside the dispatch directory, held across read-check-write-rename-fsync. Tested
with two real OS processes, not two tasks.

**F2 · An epoch identifies a writer; it does not prove that writer is dead — High.** Confirmed as
suspected, and worse: process B can also *cancel* A's dispatch, win the claim, and hold no guardian to
terminate anything. Fix: a process-lifetime ownership **lease** (exclusive advisory lock on an epoch
file, held until exit). Another process may reconcile an epoch only after acquiring that lock. A live
foreign dispatch is read-only: `status` may inspect it; `cancel`, timeout, shutdown and evidence
settlement refuse with `ownedElsewhere`.

**F3 · M3 before M4 is still a green-but-unproven window — High.** And the suggested fix is better than
mine: build Registry, Guardian, states and handlers as a **dark parallel path**, test it directly with
the M2 fakes, keep the old synchronous Dispatcher wired to production, then make **one final routing
commit** that switches `Dispatcher`/`main` and deletes `Spawner`. *"The necessary atomicity is in
activation, not in placing every implementation file and every test into one enormous commit."* Also
flags a plan inconsistency: M2 says the pid-reuse test lives in M3, the race table puts it in M4.

**F4 · Admission can resume after shutdown has passed it — High.** Check `accepting`, suspend in the
store transaction, shutdown snapshots and finds no slot, then admission installs its slot and releases
the start gate. Fix: reserve a provisional closed-gate slot **before the first await**, and have
shutdown count in-flight admissions.

**F5 · A pre-spawn phase cannot guarantee cancellation prevents the spawn — High.** Actor isolation
does not order a *resumed launch continuation* behind a termination message sent later. There is no
atomic boundary spanning the durable claim and the kernel spawn. So the M4 test "cancel while
`launching` → the spawn never happens" asserts something unachievable. Take the honest weaker
contract: cancellation before `authorizeLaunch` commits prevents the spawn; after it, spawn may race
and registration must contain before any further parent-side I/O.

**F6 · Uncertainty is invisible to other readers, and my power-loss claim was wrong — High.** The
uncertainty lives in an in-memory `Claim`, but `Stored` gains no persistence field — so a fresh or
foreign reader cannot tell an ordinary `cancelled` from one whose directory entry never flushed. And
the conservative restart outcome is the **previous** record (`running`), not absence: worker dead,
disk says live. My "benign and consistent" reasoning was wrong. Terminate-now is still better for an
ordinary crash after rename, so it is a trade rather than a dominant choice. Also: containment must be
`pending` between claim and guardian acknowledgement, not immediately `unchecked`.

**F7 · No policy for uncertain NON-terminal writes — High.** Decision (a) resolved only terminal
claims. Uncertain `write` treated as failure leaves a visible dispatch the caller was told did not
happen; treated as success, a power loss erases an acknowledged id. Uncertain `start` that proceeds
lets the worker take the task while a restart restores `queued`. Needs per-operation policy.

**F8 · `failed / owner-lost` reports an outcome never observed — High.** ADR 018 clause 9 explicitly
assigns station loss to **`cancelled`**, not backend failure. `failed` describes a worker or launch
outcome; owner loss is an orchestrator event, and in `launching` cowork does not even know whether the
spawn happened. Recovery must preserve the uncertainty rather than reinterpret it as known failure.

**F9 · `wait` has no boundary between terminal claim and completed settlement — Medium.** Resuming on
the claim returns `cancelled` with no transcript and pending containment, after which the record
materially changes. Either resume on settlement, or make pending settlement impossible to miss.

## Gaps the reviewer named for next time

- `Transaction` must not expose mutable reference state a closure can copy into a task and mutate after
  returning.
- A transaction body must not call synchronously back into the same queue — that deadlocks rather than
  interleaves; a precondition should make it fail immediately.
- The async bridge must invoke the body exactly once and resume only after the full durability result.
- The server must not accept tools before ownership reconciliation completes.
