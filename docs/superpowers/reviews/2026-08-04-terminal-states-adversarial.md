# Adversarial review — terminal states design

**Reviewer:** independent (ChatGPT gpt-5-6-pro, adversary role, isolated context)
**Target:** `docs/superpowers/specs/2026-08-03-terminal-states-design.md`
**Evidence supplied:** the design, ADR 018, ADR 022, `Sources/CoworkKit/Spawner.swift`
**Date:** 2026-08-04
**Verdict:** *"No numbered area is fully sound as written."* Nine findings — five High, four Medium.

## What survived

The reviewer explicitly confirmed these, which matters as much as the breaks:

- **Claim-before-kill is the correct terminal ordering**, once its prerequisites are enforced. The
  flaw is not the ordering — it is the missing durable transaction and process-handoff protocol
  around it.
- **One actor owning lifecycle authority is sound as an architectural principle.**
- **Two concurrent cancels have a sound intended result** (one `won`, one `alreadyTerminal`), given a
  non-reentrant claim.
- **A worker leading a different process group is not itself an obstacle** to PID-based exit
  observation — the group is used for termination, the PID for observation.
- **The existing bounded-drain strategy is correct.** The attack is on the rewrite's failure to carry
  it forward, not on what is there today.
- **`cancelled` + an uncontained process can coexist honestly** — ADR 018 clause 10 permits the
  terminal outcome to be committed before containment settles, *provided containment is reported
  separately and never claimed clean*.

## Findings

### 1 · Splitting `killpg` from reaping invalidates the pid-reuse defence — **High**

The design has the registry hold a bare pgid and kill "without asking the guardian", while the
guardian observes and reaps. That splits the one sequence that made the zombie defence work:
observe-without-reaping → kill the group while the zombie reserves the number → reap. Once two
components participate, the guardian can reap first, freeing the identifier, and a later registry-side
`killpg` can hit an unrelated group. Also conflicts with ADR 022 clause 8 (identity-checked
termination).

**Guard.** The guardian owns pid, pgid, signalling, verification and reaping *exclusively*. After the
actor durably wins a claim it sends the guardian a generation-bound termination command; the guardian
kills, verifies, reaps, acknowledges. The registry never calls `killpg` on a stored integer.

### 2 · Cancellation can win before the pgid exists, and never stop the worker — **High**

No atomic spawn-registration handshake is specified. Cancel arrives between `posix_spawn` returning
and registration: the actor durably claims `cancelled`, has no group to signal, and the worker runs
on. Second variant: cancel while `queued` — cancelling the Swift task does not prevent a later
`posix_spawn`, as the design itself concedes. For an argv-delivery backend the task content is
disclosed as part of spawning, so no later stdin guard repairs it. Violates ADR 018 clauses 5 and 7:
cancellation committed, termination not guaranteed.

**Guard.** A three-step launch protocol owned by the actor: `authorizeLaunch(id)` (permanently refuses
if already terminal) → spawn → `registerSpawn(id, pid, pgid)` returning `continue` or
`terminateBecause(ending)`. Barrier tests before spawn, inside spawn, after spawn before
registration, and immediately after.

### 3 · "The actor is the lock" does not make a durable claim atomic across `await` — **High**

Swift actors are **re-entrant at suspension points**. If `claim` reads a non-terminal record and then
awaits the staged write / rename / fsync, a second claim can enter, read the same state, and also
return `won`. Atomic rename makes each replacement atomic; it is not a compare-and-swap. Conversely,
updating actor memory before awaiting durability can make a second claim lose while the first write
later fails — then the registry kills a worker with no durable cancellation.

**Guard.** Claim validation and durable replacement must be one indivisible transaction: either
non-suspending file work inside the actor, returning `won` only after both fsyncs succeed, or
generation-CAS inside the store awaited as a single result. A persistence failure must return a fault
and must *not* run the claim-dependent `killpg`.

### 4 · A `cancelled` record can coexist with work still running outside the group — **High**

The design says the pgid is "the only worker state the authority needs" and proposes a test that the
worker's group is gone. ADR 022 clause 7 says group membership is *necessary but not sufficient*, and
requires the union of environment mark, identity ledger and group discovery. The spawner already
documents a measured grandchild in another group. The terminal state is not itself the lie — the lie
is presenting `cancelled` as proof work stopped, or recording containment `clean`.

**Guard.** Until ADR 022's discovery exists, every cancellation settles containment as `unchecked`,
never `clean`, and the API exposes that alongside `cancelled`. Check `killpg`'s result; verify
disappearance rather than treating signal delivery as termination. Test with a helper that escapes
the group.

### 5 · The read-source rewrite has no bounded shutdown, so it must hang or lose output — **High**

Wait for EOF and an escaped grandchild strands the dispatch forever. Cancel the source on process
exit and bytes already readable but unhandled are lost. Commit while a handler is still appending and
the returned transcript differs from the durable one. The current code solves this explicitly —
stop, bounded drain, wait for the readers to leave, close, construct — and the design merely
substitutes `makeReadSource` without carrying any of it forward.

**Guard.** Non-blocking descriptors on a guardian-owned serial queue; handlers drain until `EAGAIN`.
On leader termination: cutoff → bounded final drain on the same queue → cancel source → await the
cancel handler → freeze transcript → only then settle. Record whether EOF was actually observed; if
not, do not call the stream complete.

### 6 · A process source is not a replacement for the wait protocol — **High**

`makeProcessSource(.exit)` is a *notification*. It does not obtain status without reaping, does not
distinguish signal from exit code, does not keep the leader unreaped during group teardown, and does
not detect `waitpid` failure — all of which `waitid(…WNOWAIT)` + the later `waitpid` currently do.
Exit-before-activation is unclosed; the reviewer flags this as a strong hypothesis, not a confirmed
platform failure, and says a correctness design may not leave it to assumption.

**Guard.** Source as notification only. Immediately after activation, a non-reaping
`waitid(WNOHANG | WNOWAIT)` closes the already-exited race; both paths feed one exactly-once latch.
Status without reaping on notification; exactly one `waitpid` after containment. Test: exit before
creation, between creation and activation, immediately after; normal and signal exit; a child leading
its own group; no zombie after settlement.

### 7 · No shutdown barrier for the unstructured guardians on clean EOF — **Medium**

An unstructured task retained by the actor outlives the *handler*, not the *process*. If the stdio
loop returns on clean client EOF without an awaited `registry.shutdown()`, process exit bypasses the
guardian's kill, drain and settle, orphaning the worker — the same failure mode as `SIGKILL`, but on
an ordinary disconnect. ADR 018 clause 7 requires clean shutdown to claim before signalling; ADR 022
clause 5 requires active guardian shutdown.

Also raises a genuine **ADR conformance conflict**: ADR 022 clause 2 says a top-level dispatch is
bounded by the station rather than the client and keeps running when the host quits. This milestone
deliberately does not provide that station and is therefore non-conformant as written.

**Guard.** Explicit awaited shutdown: stop accepting → durably claim every live dispatch `cancelled`
→ command each guardian to contain and drain → await settlement → return. Label the milestone
non-conforming with ADR 022 clause 2 until the station exists.

### 8 · "First task-group result wins" does not preserve deadline-versus-exit truth — **Medium**

This confuses **scheduler delivery order with event order**. A delayed process-source callback and a
waking `Task.sleep` race as continuations; whichever runs first does not establish whether the exit
preceded the deadline. So a worker that finished one microsecond inside its ceiling can be reported
`timed_out`, and work that overran can be reported succeeded. ADR 018 clause 6 gives a completed
worker precedence when its ending was *observed* first.

**Guard.** When the deadline path wakes, perform a non-reaping child-state check *before* claiming
timeout; if the child already exited, submit its real result. Capture one absolute monotonic
deadline. Test with deliberately blocked source and timer executors.

### 9 · An unstructured guardian failure can strand a record forever — **Medium**

Spawn setup and `posix_spawn` currently throw, and the synchronous dispatcher catches them. Moving to
an unstructured task with no top-level catch lets the error escape: the record stays `queued` or
`running`, `wait` blocks indefinitely, and status reports live work that never existed. ADR 018
clause 1 explicitly permits launch failure to end directly as `failed`.

**Guard.** Wrap the whole guardian body; convert every pre-spawn, spawn, source-setup, I/O, wait and
reap failure into an observation submitted to the actor. `defer` unregisters the live task and closes
each source exactly once. The actor also monitors task completion.

## Gaps the reviewer named

- No implementation of `Registry`, the guardian, async handlers, transcript settlement or shutdown was
  supplied — some omissions may already be handled in code (e.g. `status` already reports
  `containment: unchecked`, which the reviewer could not see).
- ADR 019, 026 and 029 were referenced but not attached, so their cited clauses were not independently
  checked.
- Apple's documented guarantees for `makeProcessSource` on an already-exited target were not
  available; that branch needs a real macOS test rather than an assumption.
