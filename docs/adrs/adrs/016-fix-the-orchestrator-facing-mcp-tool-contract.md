# ADR 016: Fix the orchestrator-facing MCP tool contract

## Status

Accepted — 2026-08-01

## Purpose

Define the stable core MCP tools through which an orchestrator dispatches, observes, and manages v1 work.

## Context

The public MCP surface is the contract callers depend on. It must expose the v1 features without leaking storage layout, process supervision, provider protocol, or implementation language. Dynamic role tools are intended additions, but they must not destabilise or shadow the core.

## Decision

1. **Cowork exposes ten stable core tools plus zero or more role tools.** The core tools are always present. Role tools are additive and governed by [ADR 013](013-surface-roles-as-named-task-template-tools.md).

2. **The ten core tools are:**

   | Tool | Binding purpose |
   |---|---|
   | `dispatch(task, backend, workspace, interactive?) -> id` | Start one dispatch against the explicitly named visible backend. `workspace` is required and may be `null`. |
   | `send(id, message)` | Send one message to a live interactive dispatch that supports messaging. |
   | `finish(id)` | Cleanly close an interactive dispatch that is waiting for another message. |
   | `follow_up(id, task) -> id` | Start a new dispatch using a terminal predecessor's real continuation handle, inheriting backend and workspace. |
   | `status(id) -> record` | Return current lifecycle, outcome evidence, workspace, control, output, containment, persistence, and diagnostics. |
   | `output(id, cursor?, limit?) -> page` | Return one bounded page of retained worker output and protocol evidence. Private continuation handles are never returned. |
   | `wait(id, timeout) -> record` | Wait only for the caller-supplied bounded interval, then return the current record even if still live. |
   | `cancel(id) -> record` | Claim cancellation and stop further local work for a live dispatch. |
   | `list(scope?) -> records` | List dispatches for the authenticated client context by default, or the explicit station-wide scope. |
   | `capabilities(backend?) -> rows` | Enumerate visible backends and capability provenance, optionally narrowed to one identifier. |

   The `list` row is **superseded by [ADR 034](034-require-a-named-scope-on-list.md) on 2026-08-13**, under clause 11 below. It reads `list(scope) -> records` now: `scope` is required and its two words are `session` and `global`. The row above is kept as written and needs the same reading its own words already invite — *"by default"* and *"the authenticated client context"* are the resident station's vocabulary ([ADR 029](029-run-one-resident-cowork-station-per-user.md)), and where there is no admitted client context there is nothing for a default to mean. Neither the tool's name nor its return changed, so clause 1's count and clause 7's read-only rule are untouched, and `list` is the only core tool with a required argument that is not an identifier.

3. **Dispatch IDs are opaque and collision-checked.** Cowork mints a full-strength random identifier, reserves a dispatch directory with exclusive creation, and retries on collision before writing the durable record or starting work. Callers never supply IDs and infer no ordering or meaning from them.

4. **Unsupported operations are refused before side effects.** An empty `task` is refused with an `empty task` failure; `interactive=true` requires messaging support; `send` requires a live interactive state; `follow_up` requires a terminal predecessor other than `blocked`, a valid continuation handle, a visible backend, and the matching compatibility fingerprint defined by [ADR 003](003-model-workers-by-transport-and-protocol.md); and role tools require valid slots. Cowork never silently degrades an operation.

5. **`finish` and `cancel` are different.** `finish` is valid only for an interactive dispatch waiting between turns and preserves the last completed turn's verdict. `cancel` may stop running work and produces `cancelled` if it wins the terminal race.

6. **`output` is observational and paged.** It returns the currently retained entries plus cursor, terminal, current-end, redaction, and completeness facts defined by [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md). A silent or non-streaming worker may have no entries yet. Reading output never changes lifecycle or treats partial text as a verdict.

7. **Terminal management is idempotent after commitment.** Repeating `cancel` or `finish` after a terminal state returns the immutable record or a stable “not applicable” result; it does not create a second ending. `status`, `output`, `wait`, and `list` remain read-only.

8. **Live side effects route through the station.** `send`, `finish`, and `cancel` enter the station's ordering point under [ADR 017](017-route-live-management-through-the-station.md), which reaches the guardian through its private inherited channel. Callers never need a socket, a path or a process identifier.

9. **`dispatch`, `send`, and `follow_up` are not exactly-once across a lost MCP response.** V1 has no caller idempotency token. A caller that loses the response must treat retry as ambiguous, inspect `list` for the current lineage, and must not blindly issue the same write again expecting deduplication.

10. **A tool response is returned only after its accepted state change meets [ADR 021](021-persist-dispatch-state-on-the-filesystem-without-a-daemon.md)'s durability contract.** `dispatch` never returns an ID for work that began before its record existed. A persistence or control fault is returned as a fault, not an acknowledgement.

11. **Exact JSON schemas are versioned reference artefacts generated from the implementation.** This ADR owns tool names and semantic boundaries; the schema reference owns field-level syntax. Breaking a core tool name or meaning requires a superseding ADR and protocol-version change.

12. **The ten tools stay ten, and the restored features do not change that.** Standing instructions ([ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md)) and worktree provisioning and teardown ([ADR 027](027-provision-and-tear-down-dispatch-worktrees.md)) are arguments to `dispatch`, `follow_up`, and role tools. Early-stop declaration ([ADR 026](026-let-a-worker-declare-that-it-stopped-early.md)) is a surface offered to the worker, not to the orchestrator. The reader commands ([ADR 028](028-expose-dispatch-history-through-reader-commands.md)) are command-line programs outside the MCP surface. A feature earning a public tool is a change to this clause, not a consequence of shipping it.

13. **No public v1 tool is provided for fleet state, ranking, or a machine-readable event tail.** Those are not hidden aliases of a core tool.

## Consequences

- Callers can use cowork without knowing its storage, process model, or implementation language.
- The distinction between live messaging, finishing, cancellation, and follow-up is explicit.
- Role tools can come and go without changing the ten-tool core.
- Lost-response ambiguity remains a documented v1 limitation rather than a false exactly-once guarantee.
- Full opaque IDs trade a little verbosity for collision safety.

## Confirmation

The contract holds when deleting every role leaves exactly these ten tools, unsupported operations fail before side effects, IDs cannot collide with an existing record, and no caller must know a filesystem path or process identifier to manage a dispatch.

## Provenance

Re-cut from the tool table and core/role distinction in original ADR 001, role-tool material in original ADR 002, and amendments from original ADRs 008 and 009 only to remove those out-of-v1 parameters and worker-only tools.
