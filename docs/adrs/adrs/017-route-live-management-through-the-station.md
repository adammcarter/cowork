# ADR 017: Route live management through the station

## Status

Accepted — 2026-08-02

## Purpose

Route every side-effecting management operation through one ordering point inside the resident station, which reaches a live worker only through its guardian's private inherited channel.

## Context

This record previously solved a problem that no longer exists. When several cowork servers ran unaware of one another, reaching a dispatch owned by a different process required a control channel that any process could *discover*: a Unix-domain socket in the dispatch directory, a published supervisor generation, peer-UID checks on that socket, retry semantics across a reconnect, and a recovery path for a supervisor that stopped answering. Eleven clauses, all of them scaffolding for cross-process reach.

[ADR 029](029-run-one-resident-cowork-station-per-user.md) removes the premise. One station owns every dispatch, knows every guardian, and hands each guardian its channel at spawn. Nothing needs to find anything.

What survives is the reason the channel existed underneath all that scaffolding: **`send`, `finish`, `cancel`, worker completion and timeout claims must pass through one ordering point**, or two of them race and [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) cannot produce exactly one terminal result. That requirement is unchanged. Only its mechanism collapses from a discoverable socket protocol to an actor and an inherited file descriptor.

## Decision

1. **The station's lifecycle actor is the single ordering point.** Every side-effecting operation — `send`, `finish`, `cancel`, `follow_up` acceptance, timeout expiry, guardian observation and station shutdown — is serialised through it. Ordering is a property of the actor, not of a lock or a socket.

2. **A guardian's channel is anonymous and inherited, never discoverable.** The station creates the channel and passes exactly one end to the guardian at spawn, alongside its death pipe. There is no path, no bind, no published generation and no listener. A process that does not already hold the descriptor cannot reach a guardian at all.

3. **The guardian is the sole live-transport owner.** Only it may write a worker's stdin or session protocol, append an endpoint user message, close an interactive session, or cancel an active HTTP operation. The station instructs; the guardian acts.

4. **The station decides; the guardian never commits.** A guardian returns typed observations. It does not write records, publish lifecycle events, or decide a terminal state, as [ADR 029](029-run-one-resident-cowork-station-per-user.md) requires.

5. **Framed operations carry an operation identity.** A request names the dispatch, the operation kind, an operation identity and its payload. The guardian refuses a wrong dispatch, a malformed frame, an unsupported operation or an illegal lifecycle state before touching the worker, and returns the prior result if it sees the same operation identity twice. This prevents an internal retry from duplicating one `send`; it does not create caller-visible exactly-once semantics after an MCP response itself is lost.

6. **An unreachable guardian is never treated as success.** If the station's channel to a guardian is closed or unanswered, the operation reports that fact. The station verifies the guardian's recorded identity, and where the guardian is gone it settles the dispatch from the guardian's journal rather than assuming an outcome. Silence is not acknowledgement — the same rule the rest of cowork applies to workers applies here to its own components.

7. **A wedged guardian has a bounded, honest path.** Where a guardian is alive but not servicing its channel, the station may durably record the cancellation request, verify the guardian's identity again, terminate it, and contain the dispatch itself. It reports the resulting terminal and containment facts and never claims a remote provider stopped computing.

8. **Peer identity is a station concern, not a socket concern.** Client authentication happens at the station's MCP boundary under [ADR 029](029-run-one-resident-cowork-station-per-user.md). A same-UID process that knows an opaque dispatch identifier and holds a station credential may manage that dispatch, as [ADR 002](002-define-the-local-single-user-threat-model.md) and [ADR 015](015-derive-dispatch-ownership-and-lineage.md) state. This remains coordination, not isolation from a hostile same-UID process.

9. **Control payloads are not a public event stream.** Message text reaches the guardian and then becomes worker protocol evidence under [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md). Frames, descriptors and operation identities are implementation-private.

10. **Read-only operations do not touch a guardian.** `status`, `list` and paged `output` read station state and durable records; `wait` observes generations until its own bound expires. They remain answerable for a dispatch whose guardian has exited.

## Consequences

- The discoverable socket, its path, its published generation, its peer-UID check and its cross-process retry protocol all cease to exist.
- A dispatch can only be reached by the station, which is what makes `list` and management coherent for the first time.
- The ordering guarantee that [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) depends on is now enforced in memory, which is both simpler and harder to inspect from outside — it must be tested through observable behaviour rather than by reading a socket.
- A wedged guardian is still possible, and still needs the bounded path in clause 7.
- Losing the station loses every channel at once. Guardians handle that through [ADR 022](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md)'s death pipe rather than through this record.

## Confirmation

The decision is confirmed when concurrent `send`, `cancel` and a timeout against one dispatch produce exactly one terminal result; a repeated operation identity performs its effect once; an operation against a guardian whose channel is closed reports unreachable rather than success; a guardian that is alive but unresponsive is terminated and contained with truthful terminal and containment facts; no filesystem path or listener exists through which a process outside the station can reach a guardian; and `status`, `list`, `output` and `wait` all answer correctly for a dispatch whose guardian has already exited.

## Provenance

Rewritten wholesale after [ADR 029](029-run-one-resident-cowork-station-per-user.md). The previous eleven clauses described a discoverable per-dispatch Unix-domain socket with a published supervisor generation, peer-UID checks, cross-process retry and recovery-lease escalation — machinery that existed so one cowork process could reach a dispatch owned by another. The single surviving requirement, that all side effects pass through one ordering point, is kept and restated in terms of the station actor.
