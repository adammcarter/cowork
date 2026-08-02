# Implementation gaps and migration notes

This file records the **decision delta from the supplied ADR archive**. It is not a repository-code audit and does not assert which items are already implemented. The code, schemas, tests, examples, and runbooks must be checked against every item before the recut is marked implemented.

## Public surface and lifecycle

- Keep exactly ten core MCP tools plus additive role tools.
- Remove `standing` and `on_terminal` from the v1 `dispatch` schema.
- Do not expose the worker-only early-stop declaration channel; remove `needs_input` and `blocked` from the v1 lifecycle.
- Make `workspace` a required nullable argument so unconfined execution is explicit.
- Replace shortened UUID IDs with full-strength collision-checked IDs backed by exclusive dispatch-directory creation.
- Change `output` to a bounded paged contract with an opaque cursor, terminal/current-end facts, and explicit completeness/redaction metadata.
- Permit follow-up only from `succeeded` or `failed` records with a real private continuation handle, matching compatibility fingerprint, visible backend, and revalidated inherited workspace identity.
- Allow `queued` to end directly on setup failure, cancellation, owner loss, or total timeout; do not require a worker to have started before failure can be recorded.
- Route all terminal competition through one supervisor or an exclusive recovery owner; cancellation and timeout must claim before causing transport termination.
- Preserve lifecycle, control, output, containment, and persistence settlement as separate fields.
- Document that `dispatch`, `send`, and `follow_up` are not caller-visible exactly-once after a lost MCP response.

## Configuration loading and trust

- Refuse project-defined CLI backends, endpoint providers, credentials, profiles, protocols, limits, and global-role overrides.
- Permit `./cowork.toml` to select global profiles only; do not search parent directories implicitly.
- Distinguish an absent `profiles` key from `profiles = []`.
- Ignore project role files until their canonical project path and role directory are explicitly trusted in global configuration.
- Namespace trusted project role tools so they cannot shadow global roles or core tools.
- Parse a closed schema and fail on unknown keys, duplicate identifiers, unsupported protocols, malformed templates, invalid static references, or incoherent bounds.
- Load one immutable configuration and role snapshot per MCP server; remove live role reload in v1.
- Compute and record non-secret snapshot and selected-component digests.
- Validate trusted global file ownership, write permissions, canonical paths, and final symlink behaviour.
- Treat endpoint reachability and dynamic model presence as live capability facts rather than configuration syntax.

## Credentials, environments, and executable identity

- Store credential references only and reject literal secret values.
- Bind each credential reference to its trusted backend; prevent project input from naming or redirecting it.
- Resolve credentials at dispatch time, fix the value for one dispatch, and resolve again for follow-up.
- Keep endpoint credentials in reviewed authentication fields and CLI credentials in approved child-environment keys; never place them in URLs, argv, tasks, roles, workspaces, or diagnostics.
- Construct a documented allow-listed child environment instead of inheriting the MCP process environment wholesale.
- Prevent backend configuration from replacing protected `COWORK_*`, loader, identity, account, path, locale, or shell-startup keys.
- Redact exact known credential bytes before durable cowork-owned output while recording that redaction occurred and stating its limits.
- Resolve an explicit CLI executable at snapshot load, record its filesystem identity, and reverify that identity immediately before `execve`.
- Replace any `/bin/sh -c` rlimit wrapper with the private cowork exec trampoline and exact argv.

## CLI and endpoint backends

- Remove built-in or vendor-recognised CLI drivers; every CLI backend must use the generic descriptor interpreter.
- Keep task, workspace, and continuation substitutions as whole argv elements or reviewed protocol fields, never shell text.
- Restrict verdict selection to a closed tested set and mark descriptor assertions as configured rather than observed.
- Preserve CLI stdout, stderr, protocol frames, canonical result, and exit diagnostics as distinct evidence.
- Keep providers global-only and derive endpoint backends from live model discovery.
- Refuse static fallback model lists and implicit OpenAI-compatible dialect selection.
- Enforce normal TLS validation with no v1 disable switch; report explicit HTTP as insecure and refuse credential-bearing cross-authority redirects.
- Preserve endpoint finish reasons, reasoning/metadata, structured errors, tool calls, and continuation semantics without context compaction.
- Implement a code-defined endpoint worker-tool registry; do not expose host MCP tools, dispatch-management tools, arbitrary plugins, network requests, or a general shell/process runner.
- Snapshot endpoint tool authority before task disclosure and expose no local file tools when `workspace=null`.

## Profiles, capabilities, roles, and workspace

- Apply profiles uniformly to CLI and endpoint backends and enforce them on `capabilities`, `dispatch`, `follow_up`, and role tools.
- Fail static unknown profile/CLI/provider members but report a dynamically absent exact model as unavailable rather than silently dropping it.
- Return provider-level diagnostics when model discovery fails.
- Give every capability fact provenance and use tri-state values for configured-but-unverified support.
- Describe CLI workspace choices as `cwd_only` or `unconfined_same_uid`; describe endpoint choices as `tool_confined` or `no_local_filesystem`.
- Revalidate availability at dispatch and never substitute or fall back to another backend.
- Make roles data-only, deterministic, slot-closed, inspectable, snapshotted, and exactly one dispatch.
- Require role callers to supply backend, nullable workspace, and optional interactive choice; roles may not choose them.
- Resolve workspace canonical path and filesystem identity before task disclosure.
- Retain endpoint directory handles and defend every operation against traversal, symlink, and rename escape.
- Reverify CLI workspace identity immediately before launch and follow-up workspace identity before disclosure.
- Remove worktree provisioning, teardown, generic terminal commands, and optional Seatbelt claims from v1.

## Live control and output

- Give every supervisor an owner-only Unix-domain control channel in its protected dispatch directory.
- Publish supervisor PID, start time, generation, and readiness before work is reported manageable.
- Route `send`, `finish`, and `cancel` through the supervisor, serialised with worker and timer events.
- Validate dispatch and supervisor generation on every control frame and deduplicate one local retry by operation ID.
- Return `control_fault` when a live supervisor cannot be reached; never fabricate message delivery.
- Implement bounded cancellation recovery through a durable request, identity recheck, supervisor termination, exclusive recovery lease, and containment.
- Store output per dispatch rather than in shared state or a public event stream.
- Keep protocol parsing active after retention limits so pipe draining and terminal declarations continue.
- Apply explicit retained-byte, entry-size, and MCP-page bounds; record every loss or oversized marker without publishing low-entropy content digests.
- Page output with stable cursors, preserve channel-local order without overstating stdout/stderr cross-order, and encode arbitrary bytes explicitly.
- Keep terminal lifecycle independent from output completeness and expose `output_pending` or output faults until final drain and flush.

## Persistence and containment

- Reserve and flush the dispatch directory and queued record before spawning a supervisor or disclosing a task to an endpoint.
- Use complete generation-numbered replacement records with file flush, atomic rename, and directory flush.
- Protect every read-modify-write with a per-dispatch lock plus generation and supervisor-identity validation.
- Make the live supervisor the normal writer; other servers must use the control channel.
- Implement an exclusive recovery lease keyed by PID, start time, and nonce; reclaim it only after the holder is gone.
- Do not retain the original public append-only event stream, `watch`, or `timeline` as accepted v1 contracts. Any private diagnostic history must remain bounded and implementation-private.
- Preserve the death pipe, dedicated worker process group, environment mark, observed-descendant ledger, process-group membership scan, and PID/start-time checks as one containment mechanism.
- Report containment as `clean`, `fault`, or `unchecked`; define `clean` only as a completed search by the declared mechanisms.
- Treat remote endpoint cancellation as local-loop termination and best effort, never proof that provider computation or billing stopped.
- Do not claim machine-wide backend concurrency, memory, worker file-size, descriptor, hostile same-UID isolation, or complete daemonised-helper prevention.

## Distribution and verification

- Keep the product runtime in Swift and include the control protocol, output store, recovery lease, and exec trampoline in the same compiled package.
- Build a universal arm64/x86_64 macOS 14+ binary from a tagged source revision.
- Developer ID sign and notarise production releases.
- Publish and verify release checksums and a manifest whose tag, binary version, and artefact identity agree.
- Register each supported host independently and idempotently without replacing unrelated host configuration.
- Add clean-install acceptance journeys covering the ten core tools, role tools, no-backend state, CLI and endpoint dispatch, cross-process message/cancel, profile masks, workspace semantics, timeout races, output pagination/loss, owner death, persistence crash points, and containment verification.
