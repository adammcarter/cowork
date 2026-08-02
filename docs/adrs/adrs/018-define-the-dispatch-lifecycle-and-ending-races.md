# ADR 018: Define the dispatch lifecycle and ending races

## Status

Accepted — 2026-08-01

## Purpose

Own the complete v1 dispatch state machine and decide which ending wins when worker completion, cancellation, timeout, owner loss, or persistence occur concurrently.

## Context

A dispatch may complete while a timeout fires, be cancelled while its process exits, or lose its station while a result is being published. Interactive workers also end individual turns without ending the dispatch. If those cases are decided in separate records, two terminal states can be published or a cancellation-induced exit can be misreported as the worker's own failure.

The state machine must distinguish worker outcome from containment and persistence settlement.

## Decision

1. **The v1 lifecycle states are:**

   ```text
   queued -> running <-> awaiting_input
      |         |              |
      +---------+--------------+-> failed | cancelled | timed_out
                |              |
                +--------------+-> succeeded | needs_input | blocked
                                     └── declared by the worker only
   ```

   `queued` means the durable record exists and supervisor/control setup may still be starting, but no CLI worker or endpoint request has received task content. Launch or setup failure may end directly from `queued` as `failed`; cancellation, owner loss, or a total deadline may also end any non-terminal state. `awaiting_input` exists only for a live interactive dispatch between completed turns, and is **not** terminal — it is a live worker waiting for `send`.

   **There are six terminal states.** `succeeded`, `failed`, `cancelled` and `timed_out` are reached by observation. `needs_input` and `blocked` are reached **only** by a structured worker declaration under [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md); absent a declaration, a clean finish remains `succeeded` and a dirty one `failed`. The distinction that matters is liveness: `awaiting_input` is a worker still running, while `needs_input` is a worker that has gone.

2. **A turn ending is not a dispatch ending.** Only a successful interactive turn moves to `awaiting_input` while the worker remains alive; a failed turn ends the dispatch `failed`. `send` returns an awaiting worker to `running`. `finish` from `awaiting_input` closes the worker and commits the successful last turn as the terminal outcome.

3. **`follow_up` is not a lifecycle transition.** It starts a new dispatch with a new ID and a protocol continuation handle from a `succeeded` or `failed` predecessor. Cancelled and timed-out dispatches are ineligible because cowork forcibly interrupted their transport. The current backend must satisfy the compatibility fingerprint defined by [ADR 003](003-model-workers-by-transport-and-protocol.md); otherwise follow-up is refused rather than applying the handle to a changed wire or endpoint. The predecessor remains unchanged.

4. **Exactly one terminal owner writes the ending, and it is always the station.** Every worker observation, timer and control event is serialised through the station's lifecycle actor under [ADR 017](017-route-live-management-through-the-station.md). A guardian submits observations; it never commits an ending. After a station dies, its replacement commits from the guardian's journal — not as a competing claimant, but as the same authority resuming.

5. **Exactly one terminal claim wins.** The station commits generation-checked from the current non-terminal record before it causes termination or publishes an ending. Once durably committed, the terminal state is immutable, and a replayed observation for an already-terminal dispatch is discarded rather than applied. A storage failure is reported as a persistence fault and is never represented as a committed ending.

6. **A worker ending observed before another claimant wins uses the selected verdict rule.** A reaped or protocol-complete worker outranks a timer that notices the deadline a moment later.

7. **Cancellation claims before it kills.** A successful `cancel`, clean station shutdown, or detected station loss claims `cancelled` before signalling local processes or cancelling an HTTP operation. An exit caused by cowork's own cancellation cannot later be published as worker failure.

8. **A timeout claims before it kills.** The specific limit in [ADR 019](019-bound-execution-with-separate-measured-limits.md) claims `timed_out` before local termination. Diagnostics identify idle, turn, input-wait, or total deadline without creating separate terminal states.

9. **Station loss is cancellation, not backend failure.** A client disconnecting cancels nothing — [ADR 029](029-run-one-resident-cowork-station-per-user.md) keeps its dispatch running. Losing the *station* is what ends live work: guardians contain their workers and journal the fact, and the next station publishes the cancellation with station-loss provenance.

10. **Containment is orthogonal to terminal state.** After a terminal outcome is claimed, settlement records `pending`, `clean`, `fault`, or `unchecked`. A worker may be `succeeded` with `containment=fault`; the fault is never hidden and never rewrites what the worker did.

11. **Terminal and durable are separate facts.** The station may have claimed an ending in memory before state and output-settlement writes complete. Status reports `persistence_fault` or `settlement=pending` where appropriate; it never claims a durable ending that was not written.

12. **No natural-language inference adds states.** A worker that asks a question in prose and exits under a successful verdict is `succeeded`, with its question in output. Reaching `needs_input` or `blocked` requires the structured declaration channel of [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md) — the states exist, and prose is still not a way into them.

13. **Illegal transitions are refused and recorded.** Examples include `send` to a terminal dispatch, `finish` while a worker is actively running, a second terminal publication, or a follow-up without a continuation handle.

## Consequences

- Cancellation-induced exits cannot masquerade as worker failures or successes.
- Interactive turn completion remains distinct from ending the dispatch.
- Containment faults remain visible without corrupting worker outcome semantics.
- The lifecycle stays small at the cost of leaving early-stop interpretation to the caller in v1.
- Recovery logic has one canonical ordering to implement and test.

## Confirmation

The decision is confirmed by race tests in which worker completion competes with cancel and each timeout; exactly one terminal state persists, cancellation wins before its own signal-induced exit, a late containment fault remains orthogonal, and an interactive turn can cycle through `awaiting_input` without ending the dispatch.

## Provenance

Re-cut from lifecycle rules in original ADR 001, ending and reconciliation rules in original ADR 003, distinctions introduced by original ADR 008, and timeout precedence in original ADR 010. The two declared early-stop states are part of v1 and are enumerated above; [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md) owns how they are reached.
