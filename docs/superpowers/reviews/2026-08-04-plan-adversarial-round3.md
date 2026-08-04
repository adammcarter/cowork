# Adversarial review round 3 — the restructured plan

**Verdict:** *"fails its own per-milestone rule."* Twelve findings, nine High.

The reviewer's summary names the worst: M3 and M5 have no coherent compiling transition; M6 exposes
asynchronous launch and competing claims before M7 and M9 make them safe; and
`installedButNotFlushed` is still unresolved — disk can visibly say `cancelled` while cowork
deliberately sends no termination and the worker runs on indefinitely.

## What is now sound

- **Moving the compare-and-set into the store is right in principle.** Registry re-entrancy across an
  `await` does not permit two winners *if* the store serialises the whole read-validate-write-fsync
  with no internal suspension. The store becomes the linearization point. What is missing is the
  compiling API and the exact mechanism — not the choice.
- **The guardian phase machine is the correct shape** for protecting the pid-reuse invariant.
- **The source-shutdown protocol is sound at design level** — bounded per-event read, cutoff, awaited
  cancel handler, close after the barrier, freeze before settlement.
- **The `wait` registration rule is sound** — read and install the waiter in one actor turn.
- **The two-phase shutdown shape is sound.** Its only problem is arriving before what it depends on.
- **`launching` is preferable to broadening `running`** — but needs an ADR amendment and restart
  semantics.

## Findings

**F1 · M3 has no compiling transition — High.** It deletes `Spawner` and moves `Dispatcher` to an
async actor method needing a `Registry` that does not exist until M5, while `dispatch` stays sync
until M6. Suggested: keep the existing path until one atomic async cutover, **or merge M3–M6**.

**F2 · M1's `Durability` returns are ignored by the current `Dispatcher` — High.** Changing every
mutator from throw-or-succeed into a returned value silently drops error handling: an ignored
`write(.notCommitted)` permits launch with no durable record; an ignored `start` lets the worker take
the task while status says `queued`; an ignored `settle` lets `dispatch` return while status says
`running`. And "only Registry mutates" is impossible at M1 — Registry does not exist yet.

**F3 · M5 cannot offload the transaction while keeping M1's protocol — High.** Keep it synchronous and
F14 is unfixed; make the store an actor and every caller must go async before M6. Worse, a store
*actor* with an `await` inside its transaction is re-entrant exactly like the original Registry —
"serial executor" alone is not a compare-and-set. It must be an enqueued **synchronous,
non-suspending** closure whose single result is the linearization point.

**F4 · M6 exposes the spawn dual-write before M7 makes it truthful — High.** With only `queued` and
`running`, persisting before the spawn reports a worker that does not exist and persisting after
reports `queued` for one that has the task. Unavoidable without the transitional state in the *same*
commit. Also: a reserved slot does not stop a not-yet-spawned guardian launching after shutdown
claimed `cancelled` — the phase machine has no pre-spawn terminal phase.

**F5 · Timeout stays kill-before-claim for three production milestones — High.** The race becomes
reachable at M6, where concurrent claimants first exist, not at M9 where the test finally arrives.

**F6 · `installedButNotFlushed` is classified but not resolved — High.** Status reads `cancelled`, only
`.won` commands the guardian, so nothing is signalled and the worker continues — while every later
claim loses to the visible terminal record. Either define a reconciliation path (retain the claim as
durability-uncertain, expose it, retry the flush, then command) or decide explicitly that an installed
claim authorises termination. That is a decision, not something to infer.

**F7 · The handshake has no persistence-failure outcome — High.** `authorizeLaunch` returning
`.notCommitted`, or the `launching → running` transition failing at `registerSpawn`, have no branch.
Proceeding spawns on an uncommitted authorisation; refusing strands a visible `launching` forever.

**F8 · The forced-reuse test passes against the bug — High.** Its only assertion is negative
(`signalledAnyGroupAfterReaping == false`), so an implementation that never signals, never reaps or
never forces reuse passes. And M2 has no Guardian, so it cannot prove production uses the seam at all.
`ProcessControl` also does not wrap DispatchSource, so "the fake can delay an exit notification" is
unsupported.

**F9 · `launching` is not recoverable after a crash — High.** A durable `launching` record in a new
process means four incompatible realities: nothing spawned, still running, finished, or spawn failed.
No `LiveSlot` survives restart and the plan has no recovery rule, so `wait` blocks forever on work
nobody owns. Needs an epoch on live records and a startup reconciliation rule — and an ADR 018
amendment, since v1's state machine is explicitly nine states.

**F10 · Task cancellation can separate the claim from its command — Medium.** Cancel the MCP handler
while the registry awaits the transaction result: the store installs and flushes `cancelled`, the
await throws `CancellationError`, the guardian command is skipped. A submitted lifecycle transaction
must be uncancellable from the caller's side.

**F11 · The M1 evidence tests do not prove generation checking — Medium.** A `settleEvidence` that
ignores `expecting`, hard-codes `unchecked`/`false` and rewrites from its own snapshot passes. The
test never supplies a **stale** generation, checks only `state` rather than the whole verdict, and
discards the returned `Durability`. The fsync test reads through the same instance instead of
reopening.

**F12 · No migration for records the current build wrote — Medium.** `Stored` gains three
non-optional fields with synthesized `Codable` and no schema version, so every existing record fails
to decode and reports `cannotRead`. Blind defaults are unsafe: old `sawEOF` is *unknown*, not `false`.
