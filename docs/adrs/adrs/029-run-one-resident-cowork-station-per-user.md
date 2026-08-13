# ADR 029: Run one resident cowork station per user

## Status

Accepted — 2026-08-02

## Purpose

Run exactly one launchd-managed cowork station per logged-in user, serving explicit project and client contexts over authenticated loopback MCP, as the sole authority for dispatch state, management and lifecycle publication.

## Context

Nobody chose cowork's topology. MCP over stdio means each host CLI spawns its own server, so several cowork processes run with no knowledge of one another. Measured on one developer machine: two live servers with different parents, and roughly 280 recorded dispatches of which nearly all carry the same unknown root, because no server can see another's work.

Everything difficult about the current design follows from that. Shared state had to be filesystem records. Reaching a dispatch owned by another process needed a discoverable per-dispatch socket. Two processes settling the same abandoned dispatch needed recovery leases. Concurrent record writes needed generation-checked compare-and-swap. A shared event stream needed an append lock. None of that is part of dispatching work truthfully; all of it compensates for having several unaware servers.

The earlier decision to have no daemon was made to avoid installation, supervision and migration cost. That cost is real, and smaller than the cost of coordinating several equal writers through a filesystem — which is where fifteen of the forty-nine verified defects in the shipping build landed.

One station is not one process. Killing a station that directly owned a worker would leave nothing outside the worker's process group to notice, terminate it and verify containment, recreating exactly the orphan class [ADR 022](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) exists to prevent. And one process is not one context: a resident station has no meaningful working directory, so the project whose `./cowork.toml`, profiles and role tools apply must be named rather than inferred.

## Decision

1. **Exactly one station runs per logged-in user.** It is a mode of the single distributed executable, not a second binary. It holds a singleton lock carrying a station epoch and its process birthmark. A second station started by hand refuses or connects to the existing one; it never becomes a second writer.

2. **`launchd` owns the station's lifecycle.** Installation places a per-user LaunchAgent that starts the station at login, keeps it alive, and restarts it after failure. The station handles `SIGTERM` gracefully. No cowork code supervises cowork.

3. **The station is the sole authority.** It alone commits authoritative dispatch records, publishes lifecycle events, resolves backends, holds project snapshots and answers management operations. Every other cowork mode is subordinate to it.

4. **A guardian process still runs for every dispatch, and owns no authority.** It owns one worker or endpoint relay, its transport, its exact inherited descriptor set, output draining, per-dispatch evidence, local clocks, kill escalation, containment, one station-death pipe, one private observation journal, and one anonymous channel to the station. It may not commit a record, publish a lifecycle event, read project configuration or resolve a credential. Endpoint dispatches get a guardian too, so a malformed provider response kills one dispatch rather than every connected agent.

5. **Observations flow up; authority does not flow down.** A guardian durably appends a typed observation to its single-writer journal, then sends it to the station. The station's lifecycle actor orders the claim, commits the authoritative generation, publishes the derived event, and acknowledges the observation. A guardian never learns what terminal state was recorded in order to do its job.

6. **Station death is contained, not lost.** A guardian that sees EOF on its station-death pipe records station loss, cancels and contains its worker, appends its final observations and containment result to its journal, and exits. The next station replays unacknowledged observations in sequence and commits the authoritative result. Replay is idempotent by observation identity.

7. **The station serves explicit project contexts.** A project context names a canonical project root and carries that project's configuration snapshot, profiles, project-declared providers and role-tool surface. The station's own working directory is never used to infer a project. Each context has a stable logical MCP surface, and a request never drifts between contexts.

8. **Client identity is a cowork capability, not a transport artefact.** A client instance is admitted by the station and carries an explicit credential on every request. Connection identity and MCP session identifiers are not durable ownership — the protocol is entitled to remove them, and one has been removed already.

9. **SUPERSEDED 2026-08-13 — a top-level dispatch does NOT survive its client's disconnection. Closing a client ends the work it started, and cowork leaves no orphans.** Owner's ruling, and it restores the rule this clause had itself overturned.

   The superseded text read: *"A top-level dispatch survives its client's disconnection. The station accepted it, so the station owns it. A host may quit, restart or vanish; the work continues and any later authorised client can inspect or manage it by identifier."*

   **Why it is reversed.** A worker is a real process holding real resources — a workspace, a credential resolved into its environment, a network connection. A dispatch that outlives the only thing that knew it existed is an orphan by any other name, and the owner's standing rule is that cowork always ends its children and leaves nothing behind. "The station owns it" answers who is responsible in principle; it does not answer who is going to notice, and nobody was going to notice.

   **The product already behaved this way, and the record was the outlier.** `Sources/Cowork/main.swift` holds a shutdown barrier that ends the registry after the server completes, with its own comment stating the reason: cowork's workers are its own children, and leaving without ending them would hand every live dispatch to nobody. That code was never changed to match this clause. So the codebase and the owner agreed; only the ADR set disagreed, which is exactly the shape [ADR 022](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md)'s own title still describes.

   **Consequences, so nobody re-derives them.** [ADR 022 clause 2](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) — "a dispatch is bounded by the station, not by the client that asked for it" — is superseded with it and reverts to binding a worker to the client that asked. `DispatcherTests.keeps a dispatch alive after its caller exits` was an `unimplemented()` marker demanding this clause; it asserted the wrong behaviour and has been removed rather than built. The resident station keeps its other clauses — one station per user, the singleton lock, admission, capabilities — and loses the one that was its largest single justification.

10. **A worker-created dispatch is bounded by its parent through a station-issued capability.** The station gives a worker a parent-scoped capability, records a non-forgeable internal ownership edge when that capability is presented, and cancels the child when the parent ends. Lineage fields remain reporting metadata and authorise nothing, as [ADR 015](015-derive-dispatch-ownership-and-lineage.md) requires.

11. **Live work does not survive a station epoch.** Clean shutdown drains or explicitly cancels; a crash has guardians contain their own work; the relaunched station reconciles records and journals. Collecting work tomorrow requires the station to have stayed up. Persisting live transport sessions across a restart is a separate and much larger feature.

12. **The station listens on loopback only, and authenticates.** It binds `127.0.0.1` and optionally `::1`, never a routable address, validates `Origin` on every request, and requires a credential for everything but discovery. This is same-user coordination and accident prevention, not isolation from a hostile same-UID process — [ADR 002](002-define-the-local-single-user-threat-model.md) still governs that limit.

13. **Hosts that speak only stdio use a stateless bridge.** `cowork connect --stdio` resolves the station endpoint, has `launchd` start it if needed, verifies compatibility, and forwards MCP while supplying the client and project capability. It owns no store, starts no dispatch, and its death cancels nothing. Hosts that speak HTTP MCP connect directly.

14. **Compatibility is checked, never assumed.** The station exposes its MCP protocol version, tool-contract version, internal station-client protocol version, store format version, build identity and epoch. A newer bridge meeting an older station refuses with a restart-required state rather than killing it. Upgrade installs the binary, stops admitting new work, drains or explicitly cancels, terminates the old station, and verifies the new build and any store migration before reopening.

15. **Peer leader election is refused.** Electing a leader among stdio servers would need fencing, stale-leader detection, reconnection, cross-version peer compatibility and a discoverable endpoint — a daemon built badly, retaining the cross-process concerns the station exists to remove. `launchd` already owns per-user service lifecycle.

## Consequences

- The class of defect changes: several equal writers coordinating through files becomes one authority with subordinate crash guardians.
- Discoverable control sockets, recovery leases, cross-process compare-and-swap and the event-log append lock all cease to exist.
- `list` can finally mean something, because one station knows all of its clients.
- **One station failure interrupts every active dispatch and disconnects every agent at once.** Guardians, `launchd` restart, durable journals and drain-before-upgrade reduce that blast radius; nothing eliminates it. This is the trade being made deliberately.
- Installation gains a LaunchAgent, an endpoint, credentials and an upgrade procedure.
- Distribution stops being a low-risk subject: it now controls the availability and version of every connected agent.
- A resident process is a resident process. Cowork is no longer absent when the user is not dispatching.

## Confirmation

The decision is confirmed when two hosts racing to start the station produce exactly one; a manually started second station refuses; two clients in different projects receive different and correct role and profile surfaces, and no request drifts between contexts under concurrent traffic; a client disconnecting leaves its top-level dispatch running and inspectable by a later client; terminating a parent worker cancels its parent-scoped children; `SIGKILL` to the station with two live guardians contains both workers; each guardian is shown to have inherited only its own descriptors; guardian observations recorded during station death are replayed exactly once by the next station; a newer bridge meeting an older station produces a compatibility refusal rather than a silent kill; a forced upgrade cancels visibly; and deliberate mutation of the loopback bind, the `Origin` check or the credential check fails a test.

## Provenance

Supersedes the no-daemon decision in ADR 021 clause 1 and the detached-work refusal in ADR 022 clause 2, both of which were correct only under the stdio topology they assumed. Written after the measured observation that two unaware servers and roughly 280 dispatches under one unknown root are the direct consequence of that topology rather than defects within it.
