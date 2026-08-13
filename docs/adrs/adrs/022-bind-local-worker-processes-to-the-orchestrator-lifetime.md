# ADR 022: Bind local worker processes to the orchestrator lifetime

## Status

Accepted — 2026-08-01

## Purpose

Use per-dispatch supervision and multiple independent discovery mechanisms to stop every local worker process cowork can identify when its dispatch or orchestrator ends, while reporting the limits of that guarantee.

## Context

macOS does not automatically kill children when a parent dies. A vendor CLI may also create helpers in another process group or re-parent them to `launchd`. A simple `killpg` therefore cannot support the claim that closing an orchestrator stops all local work.

No unprivileged macOS mechanism provides a cgroup-equivalent that can make every descendant inescapable. The architecture must combine mechanisms that fail differently and define `clean` narrowly enough to remain true.

## Decision

1. **Every dispatch has a guardian process, and it owns no authority.** For a CLI it owns the worker process; for an endpoint it owns the local relay. It owns the transport, deadlines, kill escalation, containment verification and its own observation journal — and it owns none of the record. Ending claims and state publication belong to the station under [ADR 029](029-run-one-resident-cowork-station-per-user.md). A guardian exists for endpoint dispatches too, so that a malformed provider response kills one dispatch rather than every connected agent.

2. **A dispatch is bounded by the CLIENT that asked for it, and cowork leaves no orphans.** Closing a client ends the work it started. A worker-created dispatch remains bounded by its parent through a station-issued capability, so the whole tree ends together.

   **RESTORED 2026-08-13** by the owner's ruling, which also superseded [ADR 029 clause 9](029-run-one-resident-cowork-station-per-user.md). The text this replaces read: *"A dispatch is bounded by the station, not by the client that asked for it. ADR 029 supersedes the previous refusal of detached work: a host may quit and its top-level dispatch keeps running, owned by the station."*

   That detour lasted only in the records. This file's own title never stopped saying **bind local worker processes to the orchestrator lifetime**, and `Sources/Cowork/main.swift` never stopped doing it — its shutdown barrier ends the registry when the server completes, because cowork's workers are its own children and leaving without ending them hands every live dispatch to nobody. The clause was the outlier, not the code.

   Live work still does not survive a station epoch, and that is now a consequence rather than a caveat.

3. **A death pipe detects station loss.** Each guardian inherits a read end whose writer is held by the station. EOF causes the guardian to record station loss, cancel and contain its worker, append its final observations and containment result to its journal, and exit — even when the station was killed with `SIGKILL`. It does not decide the terminal state; the next station commits that from the journal.

4. **A guardian inherits its own death pipe and no other descriptor.** A pipe reaches EOF only when every write end is closed, so a guardian holding an earlier dispatch's write end keeps that earlier pipe open for its whole life and defeats the mechanism in clause 3 for every dispatch that preceded it. Spawning therefore closes descriptors by default rather than by enumeration, and the guardian is spawned holding exactly the read end for its own dispatch. Containment is verified with more than one dispatch live, because the single-dispatch case is the only configuration in which an inherited write end cannot be observed.

5. **The station actively monitors its guardians.** On clean station shutdown it requests cancellation explicitly rather than waiting for pipe EOF. If a guardian exits unexpectedly while the station is alive and the dispatch is non-terminal, the station reaps it, replays whatever the guardian journalled, claims cancellation where still applicable, and runs containment rather than leaving the worker unmanaged.

6. **Each CLI worker starts in a dedicated process group.** Cancellation sends `SIGTERM`, waits a bounded grace period, and then uses `SIGKILL` for verified remaining members. The guardian is never placed where killing the worker group kills the process responsible for verification.

7. **Process-group membership is necessary but not sufficient.** Before final guardian exit, cowork searches for dispatch-related processes through the union of:

   - an exec-time environment mark reserved for cowork;
   - a ledger of `(pid, start_time)` identities recorded at spawn and while descendants are observable; and
   - live membership of process groups created for the dispatch.

   Each mechanism remains because it covers processes another may miss.

8. **Termination is identity-checked.** Before signalling a recorded PID, cowork verifies its start time. It signals individual verified processes where group ownership is uncertain, limiting damage from PID or process-group reuse.

9. **Ending is claimed before cowork kills anything.** This prevents the worker's signal-induced exit from racing ahead and being published as its own success or failure. [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) owns the terminal ordering.

10. **Containment is verified after signalling.** The result is:

   - `clean` — the declared discovery mechanisms ran and found no verified survivor;
   - `fault` — a process cowork identified remains alive or a required containment action failed; or
   - `unchecked` — verification did not complete.

11. **`clean` is intentionally narrow.** It means cowork searched using its environment mark, ledger, and process-group mechanisms and found nothing. It does not prove that no helper exists. A helper with an unreadable or scrubbed environment that escaped its group before any ledger observation may remain invisible.

12. **A containment result never changes worker outcome.** It is persisted and returned as an orthogonal settlement fact. Fault and unchecked results are never collapsed into clean termination.

13. **A relaunched station settles what a dead guardian could not.** If station and guardian both disappear, the next station replays the guardian's journal, settles station-loss cancellation, searches for survivors and publishes the result. There is no lease, because there is no second claimant. Recovery is prompt rather than eventual, because `launchd` brings the station back.

14. **HTTP workers have a different boundary.** Stopping the local endpoint guardian prevents further local tool calls and requests, but cowork cannot inspect or prove termination of remote provider computation. Remote cancellation remains best effort as [ADR 002](002-define-the-local-single-user-threat-model.md) and [ADR 009](009-relay-endpoint-protocols-faithfully.md) state.

15. **This ADR does not claim filesystem sandboxing or resource completeness.** Workspace authority belongs to [ADR 014](014-treat-workspace-as-an-explicit-authority-grant.md); time and CPU bounds belong to [ADR 019](019-bound-execution-with-separate-measured-limits.md); memory, disk, descriptor, and hostile same-UID isolation are not v1 guarantees.

## Consequences

- Ordinary child trees and measured vendor-helper escape patterns are stopped or reported without a daemon.
- A guardian process exists for every dispatch, including endpoint dispatches, which bounds the station's enlarged blast radius to one dispatch per fault.
- Whole-process-table scans and descendant ledger updates add bounded overhead.
- A deliberately daemonised helper can still evade all unprivileged mechanisms; the record says less rather than lying.
- If every cowork process is absent, reconciliation waits until the next invocation.
- Endpoint cancellation cannot be equated with remote termination.

## Confirmation

The decision is confirmed only with real CLI processes, not an endpoint-only test, and only with more than one dispatch live: starting two dispatches and killing the station with `SIGKILL` must stop the direct worker and discoverable helpers of **both**, not only the most recent. A single-dispatch test cannot distinguish a working death pipe from one held open by an inherited write end. A helper that leaves the original process group must still be found by another mechanism; a surviving identified process must produce `containment=fault`; and an incomplete check must produce `unchecked`, never `clean`.

## Provenance

Re-cut from the central containment decision in original ADR 003 and the timeout correction in original ADR 010. Concurrency slots, workspace isolation, resource limits, event-stream ownership, and attribution have been moved to their own records or excluded from v1.
