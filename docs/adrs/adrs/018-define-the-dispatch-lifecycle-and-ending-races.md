# ADR 018: Define the dispatch lifecycle and ending races

## Status

Accepted — 2026-08-01

Amended — 2026-08-04. Clauses 14 to 17 were added for the `cancelled` terminal-state work: the non-terminal `launching` state, ownership as a held lease, owner loss ending `cancelled`, and durability and settlement as separate visible facts. Clauses 1 and 9 were updated to match.

## Purpose

Own the complete v1 dispatch state machine and decide which ending wins when worker completion, cancellation, timeout, owner loss, or persistence occur concurrently.

## Context

A dispatch may complete while a timeout fires, be cancelled while its process exits, or lose its station while a result is being published. Interactive workers also end individual turns without ending the dispatch. If those cases are decided in separate records, two terminal states can be published or a cancellation-induced exit can be misreported as the worker's own failure.

The state machine must distinguish worker outcome from containment and persistence settlement.

## Decision

1. **The v1 lifecycle states are:**

   ```text
   queued -> launching -> running <-> awaiting_input
      |          |           |              |
      +----------+-----------+--------------+-> failed | cancelled | timed_out
                             |              |
                             +--------------+-> succeeded | needs_input | blocked
                                                  └── declared by the worker only
   ```

   `queued` means the durable record exists and supervisor/control setup may still be starting, but no CLI worker or endpoint request has received task content. `launching` means a launch has been authorised and its outcome is not yet known; clause 14 owns it. An observed launch or setup failure may end directly from `queued` or `launching` as `failed`; cancellation, owner loss, or a total deadline may also end any non-terminal state. `awaiting_input` exists only for a live interactive dispatch between completed turns, and is **not** terminal — it is a live worker waiting for `send`.

   **There are six terminal states.** `succeeded`, `failed`, `cancelled` and `timed_out` are reached by observation. `needs_input` and `blocked` are reached **only** by a structured worker declaration under [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md); absent a declaration, a clean finish remains `succeeded` and a dirty one `failed`. The distinction that matters is liveness: `awaiting_input` is a worker still running, while `needs_input` is a worker that has gone.

   **AMENDED 2026-09-04.** `succeeded` and `failed` may now ALSO be reached with a worker's declaration in hand, under [ADR 026 clause 2](026-let-a-worker-declare-that-it-stopped-early.md) — which does not make them declared states. They are still reached by observation: the declaration is weighed against the process's own ending rather than believed over it, so a declared success meeting a nonzero exit is `failed`. What the declaration buys is the verdict's STRENGTH, and that was already true before this amendment — [ADR 026 clause 5](026-let-a-worker-declare-that-it-stopped-early.md) has always mapped a native wire's richer stop reason through the same rules, and a `stream_json_result` row has always been able to reach `succeeded (declared)`. This records that reality and adds one more door to it. **The count of terminal states does not move, and `needs_input` and `blocked` remain the only two a declaration alone can reach.**

2. **A turn ending is not a dispatch ending.** Only a successful interactive turn moves to `awaiting_input` while the worker remains alive; a failed turn ends the dispatch `failed`. `send` returns an awaiting worker to `running`. `finish` from `awaiting_input` closes the worker and commits the successful last turn as the terminal outcome.

3. **`follow_up` is not a lifecycle transition.** It starts a new dispatch with a new ID and a protocol continuation handle from a `succeeded` or `failed` predecessor. A cancelled or timed-out predecessor is eligible as well (amended 2026-09-04; until then both were refused because cowork had interrupted their transport): the worker keeps its own side of the conversation across an interruption, so a handle it wrote still names a conversation it can carry on, and the follow-up's answer says its predecessor was stopped by cowork so the caller knows the last turn may be incomplete. The current backend must satisfy the compatibility fingerprint defined by [ADR 003](003-model-workers-by-transport-and-protocol.md); otherwise follow-up is refused rather than applying the handle to a changed wire or endpoint. The predecessor remains unchanged.

4. **Exactly one terminal owner writes the ending, and it is always the station.** Every worker observation, timer and control event is serialised through the station's lifecycle actor under [ADR 017](017-route-live-management-through-the-station.md). A guardian submits observations; it never commits an ending. After a station dies, its replacement commits from the guardian's journal — not as a competing claimant, but as the same authority resuming.

5. **Exactly one terminal claim wins.** The station commits generation-checked from the current non-terminal record before it causes termination or publishes an ending. Once durably committed, the terminal state is immutable, and a replayed observation for an already-terminal dispatch is discarded rather than applied. A storage failure is reported as a persistence fault and is never represented as a committed ending.

6. **A worker ending observed before another claimant wins uses the selected verdict rule.** A reaped or protocol-complete worker outranks a timer that notices the deadline a moment later.

7. **Cancellation claims before it kills.** A successful `cancel`, clean station shutdown, or detected station loss claims `cancelled` before signalling local processes or cancelling an HTTP operation. An exit caused by cowork's own cancellation cannot later be published as worker failure.

8. **A timeout claims before it kills.** The specific limit in [ADR 019](019-bound-execution-with-separate-measured-limits.md) claims `timed_out` before local termination. Diagnostics identify idle, turn, input-wait, or total deadline without creating separate terminal states.

9. **Station loss is cancellation, not backend failure.** A client disconnecting ENDS the work it started — see [ADR 022 clause 2](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md). Losing the *station* is what ends live work: guardians contain their workers and journal the fact, and the next station publishes the cancellation with station-loss provenance. Clause 16 generalises this to the loss of any record owner, including one lost between epochs.

   **CORRECTED 2026-08-15.** The first sentence read *"A client disconnecting cancels nothing — ADR 029 keeps its dispatch running."* That was the rule the owner superseded on 2026-08-13 when [ADR 029 clause 9](029-run-one-resident-cowork-station-per-user.md) was withdrawn and [ADR 022 clause 2](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) restored. **Three records carried the same wrong sentence and only two were fixed**; this one was missed for two days and found by the clause audit of 2026-08-15. No code changed — `Registry.swift` has said `cowork_leaving_takes_every_worker_with_it` throughout, pinned by `LeavingTakesEveryWorkerJourney`. The rest of this clause, about STATION loss rather than client loss, was always right and is untouched.

10. **Containment is orthogonal to terminal state.** After a terminal outcome is claimed, settlement records `pending`, `clean`, `fault`, or `unchecked`. A worker may be `succeeded` with `containment=fault`; the fault is never hidden and never rewrites what the worker did.

11. **Terminal and durable are separate facts.** The station may have claimed an ending in memory before state and output-settlement writes complete. Status reports `persistence_fault` or `settlement=pending` where appropriate; it never claims a durable ending that was not written. Clause 17 owns how commitment is attested and how settlement is reported.

12. **No natural-language inference adds states.** A worker that asks a question in prose and exits under a successful verdict is `succeeded`, with its question in output. Reaching `needs_input` or `blocked` requires the structured declaration channel of [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md) — the states exist, and prose is still not a way into them.

13. **Illegal transitions are refused and recorded.** Examples include `send` to a terminal dispatch, `finish` while a worker is actively running, a second terminal publication, or a follow-up without a continuation handle.

14. **`launching` is a state, and it is not terminal.** `queued` means no worker holds task content. A CLI backend receives its task in argv, so the task is delivered *by* the spawn: between authorising a launch and registering the resulting process there is a window in which a real process already holds the task while the record still says `queued`. `launching` names that window. It means launch uncertainty rather than progress — after a crash, a `launching` record may mean nothing was spawned, a worker is running, a worker has already finished, or the spawn failed, and cowork cannot tell which from the record. Recovery preserves that uncertainty instead of resolving it by guessing, because a guess here decides whether a live process is left unmanaged. Broadening `running` to cover the window was considered and rejected: `running` would then include periods when no worker exists, and would be less true for every dispatch that reaches it.

15. **Ownership is a lease, not an epoch stamp.** Several cowork processes may run over one record root — during an upgrade, across a `launchd` restart, or because a user started one by hand. A process identifier or epoch written on a record names the process that wrote it; it does not prove that process is gone. Reconciling on that evidence alone is how a starting process settles another live server's `running` dispatches, and how a foreign process wins a cancellation it holds no guardian to carry out. So a process acquires an exclusive advisory lock on its epoch for its whole life, and every live record carries the epoch that holds it. Another process may reconcile that epoch's records only after **successfully acquiring** that lock, and it holds the lock through the whole reconciliation: acquisition is the liveness proof. A probe that acquires and releases proves nothing, because the owner may return the moment after the release. A record whose owner is alive is read-only to everyone else — `status` may inspect it, while cancellation, timeout, shutdown and settlement are refused by name rather than silently ignored. This is the mechanism behind clause 4: a replacement commits as the same authority resuming only once it has taken the dead epoch's lease.

16. **Owner loss ends `cancelled`, not `failed`.** Clause 9 makes station loss a cancellation rather than a backend failure; the same holds for the loss of any record owner. `failed` describes what a worker or a launch did, and owner loss is an orchestrator event — no worker outcome was observed at all. For a `launching` record cowork does not even know whether the spawn happened, so publishing a launch failure would state something nobody saw. Owner-loss cancellation carries its provenance, `containment: unchecked` and `sawEOF: unknown`, so the record says what was never checked instead of implying it was.

17. **Durability and settlement are separate visible facts.** A terminal record whose directory flush did not complete is visible but not proven durable, and a record cannot attest to the durability of its own installation: its bytes are chosen before that result exists, so `committed` lies when the flush then fails, `uncertain` lies when it succeeds, and rewriting the field afterwards raises the same question about that write. Commitment is therefore attested from outside the record, by a generation-specific marker written only after the record and its directory have flushed. Absence of the marker means uncertain, never committed, so every error points toward false uncertainty and never toward a false claim of commitment. Settlement is a separate fact again: the worker's final transcript, EOF state and containment carry their own state — `pending`, `complete`, `persistence_uncertain` or `persistence_fault` — and never disappear behind the terminal verdict. A settlement failure is reported through that state, so a waiter resumes with the fault rather than hanging on a record that will never settle. This extends clause 11.

## Consequences

- Cancellation-induced exits cannot masquerade as worker failures or successes.
- Interactive turn completion remains distinct from ending the dispatch.
- Containment faults remain visible without corrupting worker outcome semantics.
- The lifecycle stays small at the cost of leaving early-stop interpretation to the caller in v1.
- Recovery logic has one canonical ordering to implement and test.

## Confirmation

The decision is confirmed by race tests in which worker completion competes with cancel and each timeout; exactly one terminal state persists, cancellation wins before its own signal-induced exit, a late containment fault remains orthogonal, and an interactive turn can cycle through `awaiting_input` without ending the dispatch.

Clause 14 is confirmed when a cancellation arriving between spawn and registration contains the worker instead of losing it, and when a crash during a launch leaves a `launching` record that recovery ends without asserting whether a worker ever ran. Clause 15 is confirmed when two real cowork processes held at a barrier reach the same generation and exactly one wins, when the same test against a deliberately unlocked pair shows both winning, and when a process that cannot acquire a foreign lease refuses cancellation, timeout, shutdown and settlement by name while still answering `status`. Clause 16 is confirmed when killing an owner leaves `cancelled` with owner-loss provenance, `containment: unchecked` and `sawEOF: unknown`, and never `failed`. Clause 17 is confirmed when an injected directory-flush failure leaves no commitment marker and a foreign reader sees uncertainty rather than commitment, and when a terminal record whose settlement fails resumes its waiters with `persistence_fault` instead of stranding them.

## Provenance

Re-cut from lifecycle rules in original ADR 001, ending and reconciliation rules in original ADR 003, distinctions introduced by original ADR 008, and timeout precedence in original ADR 010. The two declared early-stop states are part of v1 and are enumerated above; [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md) owns how they are reached.
