# Adversarial review round 2 — the implementation plan

**Reviewer:** independent (ChatGPT gpt-5-6-pro, adversary role, isolated context)
**Target:** `docs/superpowers/plans/2026-08-04-cancelled-terminal-state.md`
**Verdict:** *"still unsafe to execute milestone-by-milestone."* Fifteen findings, ten High.

The three most dangerous, in the reviewer's own summary: timeout still kills before it claims;
cancellation has no path for persisting its final output; and a post-rename `fsync` failure leaves
`status` showing `cancelled` while the worker is alive.

## What survived

- The narrow actor-atomicity argument **is** sound. A synchronous actor-isolated `claim` calling a
  synchronous throwing store has no suspension point; blocking file I/O does not make an actor
  re-entrant, and neither `nonisolated` nor `Sendable` introduces an `await`.
- The cancel ordering is sound **as a protocol** — claim, then command, and the signal-exit loses.
- Reporting `containment: unchecked` is sound.
- Process source as notification-only, with `waitid(WNOWAIT)` for status and one late `waitpid`, is
  the correct division.
- The launch handshake solves the original orphan race (but not the `queued`-truth problem).

## Findings

**F1 · Timeout still kills before it claims — High.** Cancel got claim-before-kill; timeout did not.
It stays inside `Guardian.run()`, so the signal-induced exit can reach the registry first and commit
`failed`. ADR 018 clause 8 requires the opposite. Timeout needs the identical protocol: observation →
durable `timed_out` claim → only `.won` authorises termination.

**F2 · A cancelled record can never receive its final output — High.** `settle` refuses every update
once terminal; cancel commits with `output: nil`; the guardian's transcript arrives *after*. So the
partial answer is unreachable — and `Stored` has no containment, settlement, generation or EOF field
either. Needs a separate generation-checked `settleEvidence` transaction and store fields to hold it.

**F3 · Directory-fsync failure after rename — High.** `install` flushes the staged file, renames, then
flushes the directory. If that last flush fails the new terminal record is *already visible*, but
`claim` returns `.fault` and authorises no kill. Observable result: `status` says `cancelled`, the
worker is alive. The store must distinguish *not committed* / *committed and durable* / *installed but
durability uncertain*.

**F4 · `actor Guardian` does not serialise kill and reap — High.** Actors are re-entrant at their own
suspension points, so `terminate()` awaiting its grace period lets `run()` interleave toward reaping.
Worse, the plan's source handler calls `status(of:)` from a Dispatch callback — either it does not
compile under strict concurrency, or it runs `waitid` outside actor serialisation. Needs an explicit
phase machine; handlers may only resume a continuation.

**F5 · The shutdown loop violates claim-before-kill — High.** `_ = claim(...)` discards the outcome and
terminates anyway; and claiming/awaiting one guardian at a time lets a short-lived worker settle
`succeeded` before shutdown ever claims it. Two phases: claim everything in one actor turn, then
command only the guardians whose claim won.

**F6 · M4–M7 knowingly create orphan windows — High.** M4 is where work first outlives the handler,
but the shutdown barrier and the guardian's top-level catch do not arrive until M8. Every existing
test stays green because the tests for those failures do not exist yet. The lifetime guarantees must
land in the same milestone that makes `dispatch` return early.

**F7 · `queued` is false during the spawn window — High.** ADR 018 defines `queued` as *no worker has
received task content*. For an argv backend the task is delivered **by** the spawn, so during the
handshake barrier a real process holds the task while the record still says `queued`. Needs a durable
`launching` state, or a pre-exec gate, or amended semantics.

**F8 · Drain-to-EAGAIN can loop forever — High.** A continuously writing grandchild keeps the pipe
readable, so a handler that drains until `EAGAIN` may never return to the queue that must cut off and
cancel. The existing code has a byte budget for exactly this reason and the plan dropped it. The
`AsyncStream` `onTermination` also cancels and closes in the same callback rather than awaiting the
source's cancel handler — a queued handler can then act on a **reused** descriptor.

**F9 · The F1–F9 defence tests can pass against wrong implementations — High.** The finding I asked
for, and it is detailed:
- the forced-pid-reuse test appears in the design's table but **no milestone implements it**;
- M1 tests that `processGroup` is *readable*, which proves the identifier escapes rather than that it
  cannot;
- `async let` does not force an interleaving, and the store's own `NSLock` already guarantees one
  winner — so the two-claims test passes trivially against a registry that suspends;
- the persistence-fault test has no termination spy, so it cannot establish "no kill runs";
- the escaped-helper test never proves a helper started or survived;
- `backend: "absent"` is refused by `Dispatcher` before a guardian exists — it tests backend
  resolution, not a throw inside the guardian;
- twelve blocking calls finish concurrently on twelve threads, so the M2 timing test does not prove
  thread-free waiting;
- the M4 test accepts `queued` *or* `running` and passes even if no guardian task started.

**F10 · M1 and M2 do not compile as written — Medium.** `ProcessSpawner.run` is synchronous and calls
`guardian.runSynchronously()`, which cannot cross an actor boundary from a sync context. M2 then makes
`run()` async while listing only `Guardian.swift` as modified.

**F11 · `Registry.start` starts nothing — High.** The shown body is `guardians[id] = guardian`. No
task, no launch, no completion monitor — a literal implementation returns an id for work that never
runs. Needs a `LiveSlot` with a reserved phase, a retained task, and a generation.

**F12 · `wait` has no race protocol — Medium.** The body is `{ ... }`. Settlement between reading and
registering is missed; a timeout can return a stale live record. Waiter registration must happen
inside the actor turn, and settlement must resume every waiter exactly once.

**F13 · The registry is not compiler-enforced as sole committer — Medium.** `FileSystemDispatchRecords`
stays a public `@unchecked Sendable` class with public mutators; holding one reference privately
revokes no other alias. Split read-only from mutating capability.

**F14 · Synchronous fsync stalls the whole control plane — Medium.** The atomicity argument is right,
but one `Registry` cannot serve anything else while a durable write blocks: unrelated cancels wait, a
spawned worker sits unregistered in `registerSpawn`, shutdown cannot claim later workers. Put the
compare-and-set inside the store and run it on a blocking executor, or shard authority per dispatch.

**F15 · Illegal transitions are reported as a lost race — Medium.** `illegalEnding` becomes
`.lost(from)`, so `.lost` can carry a *non-terminal* state despite documenting "the ending that
stood". Split the outcome: `won(generation)` / `lost(terminal:)` / `refused(_)` / `persistenceFault(_)`.
