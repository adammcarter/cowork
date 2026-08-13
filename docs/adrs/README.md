# Cowork v1 Architecture Decision Records

This archive is the source-of-truth recut of the eleven supplied cowork ADRs, constrained by the supplied v1 feature boundary and reviewed for conflicting ownership, unstated control paths, and over-claimed guarantees on 2026-08-01.

The set contains **35 Accepted ADRs**, one decision purpose per Markdown document. Acceptance describes the target v1 architecture; it does **not** assert that the current code already conforms to every clarified rule. [`IMPLEMENTATION-GAPS.md`](IMPLEMENTATION-GAPS.md) records the decision delta from the supplied archive.

The set was packaged at 25 records on 2026-08-01 and grew by ten: [ADR 025](adrs/025-deliver-standing-instructions-verbatim-or-refuse.md) to [ADR 028](adrs/028-expose-dispatch-history-through-reader-commands.md) restored four subjects the recut had dropped while they were still shipping, [ADR 029](adrs/029-run-one-resident-cowork-station-per-user.md) and [ADR 030](adrs/030-maintain-a-private-station-written-lifecycle-log.md) accepted the resident station and its private lifecycle log, [ADR 031](adrs/031-name-the-conversation-tools-for-liveness.md) renamed two tools, [ADR 032](adrs/032-resolve-credentials-from-a-file-cowork-reads-itself.md) gave a credential reference a launcher-independent source, [ADR 033](adrs/033-serve-twelve-core-tools.md) moved the core tool count from ten to twelve, and [ADR 034](adrs/034-require-a-named-scope-on-list.md) made `list`'s scope a required argument of two words.

## V1 feature coverage

| V1 feature | Canonical ADRs |
|---|---|
| Dispatch workers through CLI or HTTP | ADRs 003, 007–010, 016 |
| Manage live workers: cancel, message, finish, and follow-up | ADRs 003, 016–019, 021–022 |
| List workers by capabilities | ADR 011 |
| Declare workers in configuration | ADRs 004–008 |
| Give a worker a folder or run unconfined | ADRs 010 and 014 |
| Roles as named task-template tools | ADR 013 |
| Project-selected backend profiles | ADR 012 |
| Timeout mechanics | ADR 019 |

ADRs 000–002, 005–006, 015, 017–018, and 020–024 provide the truth, trust, consistency, control, output, persistence, containment, implementation, and distribution foundations needed to make those features reliable without adding another user-facing product.

## Why the packaged count was 25

The recut's consistency pass required separate owners for six questions that were previously implicit or combined: strict configuration loading, credential/environment materialisation, endpoint tool authority, cross-process live control, bounded output retention, and recovery ownership. Keeping those questions separate is what preserves the one-purpose rule.

That pass also removed four subjects — standing instructions, worker-declared early-stop states, worktree lifecycle, and the history readers — on the grounds that they were outside the supplied v1 boundary. Three of the four were shipping at the time, and removing a shipped feature is a product decision rather than a side effect of reorganising records ([ADR 000](adrs/000-define-cowork-v1-as-truthful-dispatch.md) clause 7). All four were restored as ADRs 025 to 028.

## Deliberately outside v1

The set does not accept automatic worker selection or ranking, fallback routing, a generic terminal hook, fleets or workflow state, project-defined CLI workers, machine-wide backend concurrency, a machine-readable event-tail format other programs may depend on, unrestricted endpoint shell or host-MCP access, stronger CLI sandboxing, live work surviving a station restart, or any listener reachable from outside this machine. [`V1-SCOPE.md`](V1-SCOPE.md) is the canonical list.

Five things this section previously excluded are now accepted, each by a named record rather than by drift: standing instructions ([ADR 025](adrs/025-deliver-standing-instructions-verbatim-or-refuse.md)), the `needs_input` and `blocked` terminal states ([ADR 026](adrs/026-let-a-worker-declare-that-it-stopped-early.md)), worktree creation and teardown ([ADR 027](adrs/027-provision-and-tear-down-dispatch-worktrees.md)), the `watch` and `timeline` readers ([ADR 028](adrs/028-expose-dispatch-history-through-reader-commands.md), which refuses the event *stream* and accepts the *readers*), and a resident per-user service ([ADR 029](adrs/029-run-one-resident-cowork-station-per-user.md)). Detached work is **not** among them: [ADR 029](adrs/029-run-one-resident-cowork-station-per-user.md) clause 9 accepted it and was superseded on 2026-08-13, restoring [ADR 022](adrs/022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) clause 2 — closing a client ends the work it started.

## Reading order

Read ADRs in numeric order. They move from purpose and evidence, through configuration and worker abstractions, into the public features, then control, lifecycle, output, persistence, containment, implementation, and distribution.

## ADR index

- [ADR 000: Define cowork v1 as truthful dispatch](adrs/000-define-cowork-v1-as-truthful-dispatch.md) — Define cowork v1 as a tool that dispatches one explicitly chosen worker, manages that dispatch, and reports what happened without choosing, grading, or orchestrating work on the caller's behalf.
- [ADR 001: Define cowork's evidence and truth model](adrs/001-define-coworks-evidence-and-truth-model.md) — Define exactly what cowork may claim from worker declarations, transport observations, configuration assertions, and facts it could not verify.
- [ADR 002: Define the local single-user threat model](adrs/002-define-the-local-single-user-threat-model.md) — Define the deployment and adversary assumptions that bound every security and containment claim in cowork v1.
- [ADR 003: Model workers by transport and protocol](adrs/003-model-workers-by-transport-and-protocol.md) — Model every worker by how cowork communicates with it and by the protocol spoken over that transport, never by vendor or physical location.
- [ADR 004: Bound configuration authority by origin](adrs/004-bound-configuration-authority-by-origin.md) — Define which declarations the user and an untrusted project may supply so project files can narrow cowork without silently gaining execution, credential, or naming authority.
- [ADR 005: Load configuration as a strict immutable snapshot](adrs/005-load-configuration-as-a-strict-immutable-snapshot.md) — Parse all configuration and role data deterministically at server startup, reject ambiguity, and use the resulting immutable snapshot for discovery and dispatch.
- [ADR 006: Materialise credentials and worker environments explicitly](adrs/006-materialise-credentials-and-worker-environments-explicitly.md) — Keep credential values and execution-sensitive environment state out of configuration, command arguments, project input, and cowork's durable evidence.
- [ADR 007: Configure CLI workers with declarative descriptors](adrs/007-configure-cli-workers-with-declarative-descriptors.md) — Describe every CLI worker through trusted configuration interpreted by one generic driver, with no built-in agents or configuration-authored verdict logic.
- [ADR 008: Configure endpoint providers and discover models live](adrs/008-configure-endpoint-providers-and-discover-models-live.md) — Represent an HTTP provider as a trusted configured endpoint and derive dispatchable model backends from live discovery rather than static model declarations.
- [ADR 009: Relay endpoint protocols faithfully](adrs/009-relay-endpoint-protocols-faithfully.md) — Drive each HTTP worker as a faithful client of its selected dialect without flattening protocol continuations, declarations, errors, or metadata into plain text.
- [ADR 010: Limit endpoint workers to a snapshotted tool authority](adrs/010-limit-endpoint-workers-to-a-snapshotted-tool-authority.md) — Give an HTTP worker only the fixed cowork-owned local tools authorised for its dispatch and prevent the provider from widening that authority.
- [ADR 011: Report backend capabilities with provenance](adrs/011-report-backend-capabilities-with-provenance.md) — Let callers enumerate visible backends and their current capabilities without cowork ranking them or presenting configuration assertions as observed facts.
- [ADR 012: Select visible backends with project profiles](adrs/012-select-visible-backends-with-project-profiles.md) — Let a project narrow the user's globally authorised backends by selecting named profiles whose union controls capability visibility and dispatch authorisation.
- [ADR 013: Surface roles as named task-template tools](adrs/013-surface-roles-as-named-task-template-tools.md) — Represent each role as a validated task template that appears as its own MCP tool and mechanically starts one ordinary dispatch.
- [ADR 014: Treat workspace as an explicit authority grant](adrs/014-treat-workspace-as-an-explicit-authority-grant.md) — Define what it means to give a dispatch a workspace or explicitly run it without one on each transport.
- [ADR 015: Derive dispatch ownership and lineage](adrs/015-derive-dispatch-ownership-and-lineage.md) — Derive stable owner, parent, and root attribution for dispatch filtering without accepting caller-supplied identity claims or presenting attribution as authentication.
- [ADR 016: Fix the orchestrator-facing MCP tool contract](adrs/016-fix-the-orchestrator-facing-mcp-tool-contract.md) — Define the stable core MCP tools through which an orchestrator dispatches, observes, and manages v1 work.
- [ADR 017: Route live management through the dispatch supervisor](adrs/017-route-live-management-through-the-station.md) — Route every live `reply`, `finish`, and `cancel` operation to the one supervisor that owns the dispatch, including when another local cowork process issued the request.
- [ADR 018: Define the dispatch lifecycle and ending races](adrs/018-define-the-dispatch-lifecycle-and-ending-races.md) — Own the complete v1 dispatch state machine and decide which ending wins when worker completion, cancellation, timeout, owner loss, or persistence occur concurrently.
- [ADR 019: Bound execution with separate measured limits](adrs/019-bound-execution-with-separate-measured-limits.md) — Bound dispatch execution with separate measured limits for observable silence, individual turns, caller input waits, total wall time, endpoint tool loops, and per-process CLI CPU consumption.
- [ADR 020: Capture and retain worker output without silent loss](adrs/020-capture-and-retain-worker-output-without-silent-loss.md) — Capture worker output and protocol evidence in bounded per-dispatch storage, expose it incrementally, and make every redaction, omission, or retention limit explicit.
- [ADR 021: Persist dispatch state durably on the filesystem](adrs/021-persist-dispatch-state-durably-on-the-filesystem.md) — Use durable generation-checked filesystem records so the station's authoritative dispatch state survives a crash and can be reconciled on restart. (Its filename read `...-without-a-daemon` until 2026-08-13 — the decision [ADR 029](adrs/029-run-one-resident-cowork-station-per-user.md) reversed. The claim that a rename was too expensive because "every cross-reference in the set names it" was never measured: the path appeared **7 times in 7 files**, two of them Markdown links. `tools/validate_adrs.py` now refuses a filename that disagrees with its record's title, so this cannot drift again unnoticed.)
- [ADR 022: Bind local worker processes to the orchestrator lifetime](adrs/022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) — Use per-dispatch supervision and multiple independent discovery mechanisms to stop every local worker process cowork can identify when its dispatch or orchestrator ends, while reporting the limits of that guarantee.
- [ADR 023: Implement cowork in Swift](adrs/023-implement-cowork-in-swift.md) — Implement cowork's v1 runtime and role-template layer in Swift using the official Swift MCP SDK and direct POSIX process-control APIs.
- [ADR 024: Distribute cowork as a prebuilt macOS binary](adrs/024-distribute-cowork-as-a-prebuilt-macos-binary.md) — Ship cowork v1 as a prebuilt universal macOS binary and register that binary independently with each supported host CLI rather than compiling during installation.
- [ADR 025: Deliver standing instructions verbatim or refuse](adrs/025-deliver-standing-instructions-verbatim-or-refuse.md) — Define how caller-supplied standing prose reaches a worker unaltered on every transport, and require the dispatch to be refused by name where it cannot.
- [ADR 026: Let a worker declare that it stopped early](adrs/026-let-a-worker-declare-that-it-stopped-early.md) — Add two declared terminal states so a worker that stopped for a question or a missing grant is distinguishable from one that finished or failed.
- [ADR 027: Provision and tear down dispatch worktrees](adrs/027-provision-and-tear-down-dispatch-worktrees.md) — Let a caller give a dispatch a freshly provisioned working directory and declare a teardown command, with a settlement rule that never destroys unresolved evidence.
- [ADR 028: Expose dispatch history through reader commands](adrs/028-expose-dispatch-history-through-reader-commands.md) — Give a person two read-only command-line views of what is running and what happened, without adding a public event-stream contract that would freeze cowork's storage format.
- [ADR 029: Run one resident cowork station per user](adrs/029-run-one-resident-cowork-station-per-user.md) — Run exactly one launchd-managed cowork station per logged-in user, serving explicit project and client contexts over authenticated loopback MCP, as the sole authority for dispatch state, management and lifecycle publication.
- [ADR 030: Maintain a private station-written lifecycle log](adrs/030-maintain-a-private-station-written-lifecycle-log.md) — Maintain one private append-only lifecycle log, written only by the resident station, so cowork can present ordered cross-dispatch history without giving that log lifecycle authority or exposing its file representation as an interface.
- [ADR 031: Name the conversation tools for liveness](adrs/031-name-the-conversation-tools-for-liveness.md) — Rename `send` to `reply` and `follow_up` to `resume`, so the two tools say which one leaves the worker alive.
- [ADR 032: Resolve credentials from a file cowork reads itself](adrs/032-resolve-credentials-from-a-file-cowork-reads-itself.md) — Give a credential reference a launcher-independent fallback, so that when the process environment supplies no value a key present on the machine is still resolved however cowork was started, and a failure to reach it is never reported as the key being absent.
- [ADR 033: Serve twelve core tools](adrs/033-serve-twelve-core-tools.md) — Record that the core MCP surface is twelve tools rather than ten, by admitting `catalogue` and `hands` to it, so the published contract and the served list state the same number.
- [ADR 034: Require a named scope on `list`](adrs/034-require-a-named-scope-on-list.md) — Make the view `list` answers an explicit, required argument of two closed words, so that neither the whole records root nor one session's work is ever chosen for a caller by a default it did not type.

## Supporting files

- [`V1-SCOPE.md`](V1-SCOPE.md) — the supplied feature boundary and its binding interpretation.
- [`SUBJECT-OWNERSHIP.md`](SUBJECT-OWNERSHIP.md) — the one canonical owner for each cross-cutting question.
- [`SOURCE-MAP.md`](SOURCE-MAP.md) — where each recut ADR draws from the original eleven.
- [`IMPLEMENTATION-GAPS.md`](IMPLEMENTATION-GAPS.md) — decisions that differ from, narrow, or complete the supplied records.
- [`VALIDATION.md`](VALIDATION.md) — structural, link, scope, and semantic checks performed before packaging.
- [`tools/validate_adrs.py`](tools/validate_adrs.py) — the structural, link and scope validator. It runs on every commit through `.githooks/pre-commit`, which is the only reason it is worth anything: it sat unrun on four errors for the life of the set.
- [`ORIGINAL-SOURCE-MANIFEST.tsv`](ORIGINAL-SOURCE-MANIFEST.tsv) — hashes of the supplied archive and its eleven source ADRs. It hashes something that is NOT in this repository, which is why it survives while the in-tree hash manifests did not; [`VALIDATION.md`](VALIDATION.md) records that removal and its reason.
