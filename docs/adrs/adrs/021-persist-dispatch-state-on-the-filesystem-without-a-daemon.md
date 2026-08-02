# ADR 021: Persist dispatch state durably on the filesystem

## Status

Accepted — 2026-08-01

## Purpose

Use durable generation-checked filesystem records so the station's authoritative dispatch state survives a crash and can be reconciled on restart.

## Context

This record was written when several host CLIs each ran their own cowork server and needed shared state to arbitrate between them. [ADR 029](029-run-one-resident-cowork-station-per-user.md) removed that premise: one resident station is now the sole authority, and nothing competes for a record.

What survives is the harder half. A station can still die between deciding something and persisting it, and the station that replaces it must know exactly what was true. Atomic rename prevents a torn reader but does not by itself flush to stable storage, and a record returned to a caller before it is durable is a promise cowork cannot keep.

## Decision

1. **The store exists for crash durability, not for coordination.** [ADR 029](029-run-one-resident-cowork-station-per-user.md) makes one resident station the sole authority, so records no longer arbitrate between competing writers. They exist so that a station which dies mid-flight can be replaced by one that knows exactly what was true. Generations, atomic replacement and flushing all survive for that reason; cross-process locking and leases do not.

2. **The store is private to the current account.** Its root and dispatch directories are owner-only, sensitive files are mode `0600`, and cowork refuses a store path or dispatch component that is symlinked, not owned by the current UID, or writable by another user.

3. **A dispatch directory is reserved before an ID is returned.** Cowork mints a full-strength random ID and creates its directory exclusively. A collision retries with another ID; an existing directory is never adopted as a new dispatch.

4. **The queued record is durable before work begins.** Cowork writes immutable configuration, lineage, backend, workspace, limit, and authority snapshots to a temporary file in the reserved directory, flushes it, atomically renames it to the authoritative record, and flushes the directory before starting a supervisor, CLI process, or endpoint request.

5. **Failure to install the write-ahead record means no dispatch.** Cowork returns a persistence fault and discloses no task to a worker or provider.

6. **The per-dispatch record is the authoritative current state.** Every version carries a monotonic generation. A writer creates and flushes a complete replacement and atomically renames it over the prior version. Readers see a complete old or new record, never a partially encoded one.

7. **Mutations are generation-checked and serialised inside the station.** The station's lifecycle actor serialises the read-modify-write sequence; no filesystem lock is required, because no other process holds a write capability. Generations remain, as durable revisions, wait cursors and replay checkpoints — and as the check that a replayed observation does not overwrite a newer ending.

8. **The station is the only mutation owner.** No guardian, bridge, reader or declaration process may write an authoritative record, and none is given the capability to. A process that can open a record still may not rewrite it.

9. **Recovery is startup reconciliation, not a contested claim.** A relaunched station replays each guardian's unacknowledged observations in sequence and commits the authoritative result. Replay is idempotent by observation identity, so a crash between append and acknowledgement costs a duplicate submission rather than a duplicate ending. There is no lease, because there is no second claimant.

10. **Terminal, control, output, containment, and persistence settlement are separate fields.** A terminal lifecycle value does not imply that output has drained, containment is clean, or every write succeeded. Status exposes `pending`, `fault`, or `unchecked` facts rather than filling absent evidence with success.

11. **A permanent write failure remains visible.** A process that cannot persist a required update reports the fault to its live caller when possible and uses a separately pre-opened emergency marker where possible. It never claims that a state was durable when the filesystem rejected it. Recovery treats ambiguous state conservatively and does not invent worker success.

12. **Reconciliation runs once, at station startup.** It verifies recorded process identities, replays guardian journals, settles station-loss cancellation and retries containment. Because `launchd` restarts the station, recovery is prompt rather than waiting for a user to happen to invoke cowork again.

13. **Read operations do not infer an ending from absence alone.** `status`, `list`, `wait`, and `output` may trigger or observe reconciliation, but a missing process without the required identity and recovery checks is not automatically labelled success or failure.

14. **Lifecycle history is derived storage and belongs to its own record.** [ADR 030](030-maintain-a-private-station-written-lifecycle-log.md) owns the private station-written lifecycle log beneath the reader commands. This record owns the authoritative per-dispatch state only. What is refused here remains the format rather than the commands: no external program may depend on a path, a segment, an encoding or a field schema, and there is no exactly-once public delivery promise.

15. **Retention and deletion are implementation policy constrained by unresolved evidence.** Active dispatches and records with control, output, containment, or persistence faults are not removed as ordinary completed history. Raw paths and encodings are not public contracts.

## Consequences

- Every accepted dispatch is knowable before it can execute.
- One authority writes state, so a newer terminal or control result cannot be silently lost by a competing writer.
- Recovery is prompt rather than eventual, because `launchd` brings the station back rather than waiting for a user to invoke cowork.
- A station outage is a window in which no record advances, which is the cost of the same change.
- Disk-full and hardware failures can be exposed but cannot be made impossible.
- Public monitoring remains available through `status`, `list`, `wait`, and paged `output`, not a raw event file.

## Confirmation

The decision is confirmed by crash and concurrency tests at every write boundary: no worker exists without a durable queued record; readers see only complete generations; stale writers cannot overwrite newer state; a replayed guardian observation is committed exactly once; PID reuse does not authorise anything; and a failed durable write is returned as a fault rather than a committed outcome.

## Provenance

Re-cut from write-ahead, filesystem-store, atomic-rename, and reconciliation material in original ADRs 001 and 003. The original public append-only event *format* stays excluded; its readers are restored as commands by [ADR 028](028-expose-dispatch-history-through-reader-commands.md), under the supplied v1 boundary rather than retained as a second purpose inside this record.
