# Cowork v1 scope

## Supplied feature boundary

### Key features

- Dispatch workers via CLI or HTTP.
- Manage workers as they run, for example cancel, follow up, and message.
- List workers based on capabilities to avoid guesswork.
- Declare workers in a config file.

### Secondary features

- Give a worker a folder to work in, or leave it unconfined.
- Roles: named task templates that appear as their own tools.
- Group backends into profiles a project can select from.
- Timeout mechanics to avoid dead workers.

### Shipped behaviour the boundary keeps

The supplied list above is a feature summary, not an inventory. These are inside v1, each with a single owning record, and this list says which ones exist in the build rather than implying all of them do.

**Built, with source and passing acceptance coverage:**

- standing instructions delivered verbatim or refused by name — [ADR 025](adrs/025-deliver-standing-instructions-verbatim-or-refuse.md);
- worker-declared `needs_input` and `blocked` terminal states — [ADR 026](adrs/026-let-a-worker-declare-that-it-stopped-early.md);
- worktree provisioning and declared teardown — [ADR 027](adrs/027-provision-and-tear-down-dispatch-worktrees.md).

**Decided and not built.** In scope, owned, and absent from the build today:

- project-declared endpoint providers, namespaced and never shadowing — [ADR 004](adrs/004-bound-configuration-authority-by-origin.md). `ProjectFile` carries a profile selection and nothing else; ADR 004 clause 8 says in its own text that refusing a collision "changes shipping behaviour and is not a description of it";
- the `watch` and `timeline` reader commands — [ADR 028](adrs/028-expose-dispatch-history-through-reader-commands.md). The only subcommand the binary serves is `monitor`.

This split is here because the sentence it replaces — *"These five ship today, each with source and passing acceptance coverage"* — was false for two of the five, measured 2026-08-13. A boundary document is what every scope argument defers to, so a wrong claim in it makes every argument downstream unreliable. Naming an unbuilt decision as unbuilt costs nothing; naming it as shipped costs the next reader their bearings.

One thing left the exclusion list with [ADR 029](adrs/029-run-one-resident-cowork-station-per-user.md), deliberately rather than by drift: cowork installs a resident per-user service, previously refused as a daemon and now accepted, because coordinating several unaware servers through a filesystem cost more than running one.

**A dispatch does NOT outlive the client that started it.** This paragraph previously said the opposite, on ADR 029 clause 9. That clause was superseded on 2026-08-13 by the owner's ruling and [ADR 022](adrs/022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) clause 2 was restored with it: closing a client ends the work it started, and cowork leaves no orphans. The build never behaved any other way — `Sources/Cowork/main.swift` holds a shutdown barrier that ends the registry when the server completes — so this document was the last place in the set still carrying the reversed rule.

Removing a shipped feature is a product decision and needs its own record. None of these may be dropped as a side effect of reorganising the set.

## Binding interpretation used by the ADR set

1. **The list is the v1 product boundary, not merely a launch checklist.** Supporting architecture is accepted only where it is necessary to make a listed feature truthful, safe, durable, manageable, or distributable.
2. **Dispatch means one caller-selected backend and one lifecycle.** Cowork does not rank, route, retry across workers, or manage aggregate workflow state.
3. **CLI and HTTP are transport families, not product tiers.** Vendor and physical location do not create additional worker kinds.
4. **Manage includes the twelve stable core operations.** In addition to starting work, callers can reply to and finish a supported live session, resume through a real continuation handle, inspect status and paged output, wait for a bounded interval, cancel, list, inspect capabilities, read an endpoint's own model listing, and establish whether one named backend can write a file. The count was ten in [ADR 016](adrs/016-fix-the-orchestrator-facing-mcp-tool-contract.md) and is twelve under [ADR 033](adrs/033-serve-twelve-core-tools.md), which admits `catalogue` and `hands`; the two names changed under [ADR 031](adrs/031-name-the-conversation-tools-for-liveness.md).
5. **Management is centralised, not cross-process.** One resident station owns every dispatch, so a live operation is ordered by the station and reaches the worker through its guardian's private channel. No caller holds a worker's pipes and none needs to find another process.
6. **Capabilities are facts with provenance.** Cowork reports current availability, supported operations, workspace semantics, and evidence strength. It does not report quality, preference, cost ranking, or recommended use.
7. **Workers are declared in trusted global configuration, with one narrow exception.** A project may select global profiles and may declare a namespaced endpoint provider that carries no credential and is refused by name on collision. It cannot introduce executables, credentials, protocols, limits, or shadowed names.
8. **Configuration is snapshotted per context.** Discovery, role tools and dispatch use one strict immutable global snapshot per station epoch and one per project context, so the advertised object cannot change before invocation and no request drifts between projects.
9. **A folder or unconfined is an explicit required choice.** A CLI folder is a current-working-directory grant, not a sandbox. An endpoint folder confines cowork-owned file tools. An endpoint with no folder receives no local filesystem tools.
10. **Roles are task templates only.** They expose named tools with declared slots and mechanically start one ordinary dispatch; they do not select a backend, workspace, profile, timeout, or nested workflow.
11. **Profiles are global allow-lists selected by a project.** They cover both CLI and endpoint backends, form a set union, and narrow every dispatch path without defining order or fallback.
12. **Timeouts are separate measured bounds.** Idle, turn, input-wait, total, tool-loop, and per-process CPU limits say what was measured and never claim semantic progress or a diagnosed hang.
13. **Output is a management surface, not a public event stream.** Cowork retains bounded protocol evidence per dispatch and exposes it through paged `output`; loss, redaction, and incompleteness are explicit.
14. **Safety machinery is not a new product feature.** Write-ahead state, guardian channels, process containment, credential handling and reconciliation exist to make dispatch management truthful. Cowork now does run a resident per-user service, decided in ADR 029; that service is not a queue, a workflow engine or a scheduler, and none of this machinery makes it one.

## Explicitly excluded from v1

- automatic worker selection, ranking, fallback, hedging, grading, or cost optimisation;
- fleets, teams, juries, workflow graphs, schedulers, queues, budgets, or quotas;
- project-defined CLI backends, project credentials, project-defined profiles, or **silent** shadowing of any global name;
- machine-wide backend concurrency arbitration;
- a machine-readable event-tail format other programs may depend on;
- unrestricted endpoint shell or host-MCP access;
- hostile same-UID CLI sandboxing, multi-user service isolation, or proof of remote-provider cancellation;
- live work surviving a station restart, logout or reboot; and
- any listener reachable from outside this machine.

## Change rule

A proposed feature outside this boundary must supersede ADR 000 and the specific owner ADRs it changes. It cannot enter v1 solely as a configuration key, optional tool, hidden mode, or implementation convenience.
