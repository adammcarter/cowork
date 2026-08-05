# Cowork v1 Architecture Decision Records

This archive is the source-of-truth recut of the eleven supplied cowork ADRs, constrained by the supplied v1 feature boundary and reviewed for conflicting ownership, unstated control paths, and over-claimed guarantees on 2026-08-01.

The set contains **25 Accepted ADRs**, one decision purpose per Markdown document. Acceptance describes the target v1 architecture; it does **not** assert that the current code already conforms to every clarified rule. [`IMPLEMENTATION-GAPS.md`](IMPLEMENTATION-GAPS.md) records the decision delta from the supplied archive.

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

## Why the final count is 25

The v1 boundary removes standing instructions, worker-declared early-stop states, worktree lifecycle, fleets, backend concurrency, and public event readers. The final consistency pass nevertheless required separate owners for six questions that were previously implicit or combined: strict configuration loading, credential/environment materialisation, endpoint tool authority, cross-process live control, bounded output retention, and recovery ownership. Keeping those questions separate is what preserves the one-purpose rule.

## Deliberately outside v1

The set does not accept automatic worker selection or ranking, fallback routing, standing instructions, `needs_input` or `blocked` terminal states, worktree creation or teardown, a generic terminal hook, fleets or workflow state, project-defined workers, machine-wide backend concurrency, a public `watch`/`timeline` event interface, stronger CLI sandboxing, detached jobs, or a persistent daemon.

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
- [ADR 021: Persist dispatch state on the filesystem without a daemon](adrs/021-persist-dispatch-state-on-the-filesystem-without-a-daemon.md) — Use durable generation-checked filesystem records so local cowork processes can observe and recover dispatch state without a persistent service.
- [ADR 022: Bind local worker processes to the orchestrator lifetime](adrs/022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) — Use per-dispatch supervision and multiple independent discovery mechanisms to stop every local worker process cowork can identify when its dispatch or orchestrator ends, while reporting the limits of that guarantee.
- [ADR 023: Implement cowork in Swift](adrs/023-implement-cowork-in-swift.md) — Implement cowork's v1 runtime and role-template layer in Swift using the official Swift MCP SDK and direct POSIX process-control APIs.
- [ADR 024: Distribute cowork as a prebuilt macOS binary](adrs/024-distribute-cowork-as-a-prebuilt-macos-binary.md) — Ship cowork v1 as a prebuilt universal macOS binary and register that binary independently with each supported host CLI rather than compiling during installation.

## Supporting files

- [`V1-SCOPE.md`](V1-SCOPE.md) — the supplied feature boundary and its binding interpretation.
- [`SUBJECT-OWNERSHIP.md`](SUBJECT-OWNERSHIP.md) — the one canonical owner for each cross-cutting question.
- [`SOURCE-MAP.md`](SOURCE-MAP.md) — where each recut ADR draws from the original eleven.
- [`IMPLEMENTATION-GAPS.md`](IMPLEMENTATION-GAPS.md) — decisions that differ from, narrow, or complete the supplied records.
- [`VALIDATION.md`](VALIDATION.md) — structural, link, scope, and semantic checks performed before packaging.
- [`tools/validate_adrs.py`](tools/validate_adrs.py) — reproducible structural and scope validator used for the packaged set.
- [`ORIGINAL-SOURCE-MANIFEST.tsv`](ORIGINAL-SOURCE-MANIFEST.tsv) — hashes of the supplied archive and its eleven source ADRs.
- [`MANIFEST.tsv`](MANIFEST.tsv) and [`SHA256SUMS`](SHA256SUMS) — package inventory and integrity hashes.
