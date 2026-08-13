# ADR 015: Derive dispatch ownership and lineage

## Status

Accepted — 2026-08-01

## Purpose

Derive stable owner, parent, and root attribution for dispatch filtering without accepting caller-supplied identity claims or presenting attribution as authentication.

## Context

Several host CLIs can run cowork at once, and a CLI worker may itself invoke cowork. `list` must default to the dispatches belonging to the current orchestrator rather than mixing every process on the machine, while still allowing an explicit machine-wide view.

Attribution is useful for management and filtering, but the same-UID threat model means it cannot be an unforgeable security identity.

## Decision

1. **Every dispatch records `owner`, `parent`, and `root`.** `owner` identifies the MCP server process that accepted it. `parent` identifies the immediate orchestrator dispatch or host session. `root` identifies the top host session in the chain.

2. **Callers cannot supply attribution fields.** No public tool argument accepts owner, parent, or root.

3. **Nested CLI attribution rides a constructed environment.** Cowork injects the current dispatch ID and root ID into a CLI worker using reserved `COWORK_*` variables that configuration cannot override. A cowork process started from that worker derives its parent and root from those values.

4. **Host-session identifiers are used only when verified for that host integration.** Guessed environment-variable names are not probed. A compatibility variable may remain only when its legacy use and weaker provenance are documented.

5. **Identity is station-issued, not process-derived.** A dispatch records the station epoch, the admitted client context and the project context. Process ID plus start time no longer identifies an accepting server, because there is one station rather than one server per host. Where a process identity is still needed — a guardian, a worker — it remains PID plus start time, because a bare PID is reused.

6. **Unknown host attribution is unique, not a shared bucket.** When no host session can be derived, cowork mints a server-instance root ID. Unrelated unknown sessions are never grouped under one common `s_unknown` value.

7. **`list` defaults to the current root.** An explicit `scope=all` returns every dispatch visible to the same user on the machine. Filtering changes presentation only; it is not an access-control boundary.

   **Superseded by [ADR 034](034-require-a-named-scope-on-list.md) on 2026-08-13.** The clause is kept as written, because what it was decided on is what a later reader needs. What changed: `scope` is REQUIRED, there is no default, and the wide view's word is `global` rather than `all`. The default was safe under the resident station this set assumes — a stable admitted client context makes "the current root" a durable identity a caller keeps across restarts. That station does not exist, and a cowork with no host session handed to it mints a fresh root, so defaulting to it would have hidden a dead predecessor's records from the very process recovering them: the case [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 9 sends a caller to `list` for. The last sentence stands unchanged, and so does everything a scope may not do — clauses 2, 8 and 10 are untouched.

8. **Attribution is cooperative metadata, not authentication.** A same-UID process may forge environment values if it deliberately chooses to. Cowork uses lineage to organise the user's work, never to authorise credentials, workspaces, profiles, or cancellation rights. Any same-UID cowork instance that knows a dispatch ID can manage it.

9. **Ownership is tiered, and it is carried by a station-issued capability rather than by these fields.** Every dispatch belongs to the station. A dispatch started *by a worker* is additionally bound to that worker's dispatch: the station issues the worker a parent-scoped capability, records a non-forgeable ownership edge when the capability is presented, and cancels the child when the parent ends. The two ideas stay separate: `parent` and `root` say who asked and are forgeable per clause 8; the capability says what the station itself granted, and is not. [ADR 029](029-run-one-resident-cowork-station-per-user.md) owns the mechanism.

   This clause previously said the death pipe carried tiered ownership. That was correct when a worker ran its own cowork server whose pipe could close; it is false once every worker connects to one resident station.

10. **No decision to kill, refuse, or grant may read `owner`, `parent`, or `root`.** These fields exist for filtering and display. A containment sweep, a cancellation, a credential grant, and a workspace grant each derive their authority from process lifetime or configuration origin, never from attribution. Forging an attribution field must change what a caller sees and nothing about what cowork does.

11. **Endpoint dispatches inherit the accepting server's lineage.** They do not receive local environment variables because there is no worker process; attribution lives in the dispatch record.

12. **Lineage is immutable for a dispatch.** The derived values are included in the durable write-ahead record and every later status result.

## Consequences

- Each orchestrator can list its own dispatch tree by default across a shared filesystem store.
- Nested CLI dispatches remain attributable without an extra caller argument.
- Attribution remains honest about its same-UID forgery limit.
- Host integrations need verified evidence before adding a session-variable probe.

## Confirmation

The decision is confirmed when two unrelated host processes never share an unknown root, a nested CLI worker's child dispatch retains the original root, recycled PIDs do not adopt old work, and caller arguments cannot alter lineage. Tiered ownership is confirmed separately and in both directions: killing a CLI worker must end the dispatches that worker started, and forging a `parent` value must change nothing about what cowork kills, refuses, or grants.

## Provenance

Re-cut from the attribution and filtering section of original ADR 001 and the environment-attribution rule in original ADR 003, with the shared `s_unknown` ambiguity removed.
