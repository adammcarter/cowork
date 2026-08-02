# ADR 010: Limit endpoint workers to a snapshotted tool authority

## Status

Accepted — 2026-08-01

## Purpose

Give an HTTP worker only the fixed cowork-owned local tools authorised for its dispatch and prevent the provider from widening that authority.

## Context

An endpoint model runs outside the user's machine, but cowork may execute local tools on its behalf. Passing through the host orchestrator's MCP surface, accepting provider-defined tools, or exposing an unrestricted command runner would turn an ordinary endpoint dispatch into broad local authority that the caller did not grant.

Workspace confinement is enforceable for endpoint tools only when every offered tool obeys the same boundary. A generic shell would invalidate that claim even if file APIs themselves were careful.

## Decision

1. **The v1 endpoint tool registry is code-defined and closed.** It contains only reviewed cowork-owned worker tools. Exact names and schemas live in the generated endpoint-tool reference; configuration may enable a reviewed subset but cannot define a new tool or supply executable code.

2. **Tool authority is computed and snapshotted before task disclosure.** The dispatch record stores the registry version, enabled tool identifiers, schemas, workspace semantics, and relevant limits. A provider cannot register, rename, or add tools during a conversation.

3. **No host-orchestrator authority is passed through.** Endpoint workers cannot invoke the host's MCP tools, cowork's dispatch-management tools, other dispatches, role tools, credentials, or arbitrary connector capabilities.

4. **V1 exposes no unrestricted local execution tool to an endpoint.** The registry contains no general shell, process-spawn, arbitrary network-request, dynamic plugin, or user-script tool. Adding one would change the workspace and threat guarantees and requires a superseding ADR.

5. **Filesystem tools are conditional on a workspace grant.** With a workspace, every file operation is constrained by [ADR 014](014-treat-workspace-as-an-explicit-authority-grant.md). With `workspace=null`, no local filesystem tool is offered. The model cannot request a wider path after dispatch begins.

6. **Every call is validated before side effects.** Cowork rejects unknown names, malformed arguments, duplicate or reused call identifiers where the dialect forbids them, calls outside the enabled subset, and paths or operations outside the workspace grant. The refusal is returned as a protocol tool result and retained as evidence.

7. **Tools do not receive endpoint credentials.** Authentication material is used only by the HTTP client as [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) specifies. It is never included in a tool schema, argument, result, or environment.

8. **Tool effects are serialised per dispatch unless a tool's reviewed contract explicitly permits parallel execution.** Cowork does not infer that two provider calls are safe to race. Duplicate retries are not claimed to be exactly once unless the individual tool contract provides an idempotency mechanism.

9. **Tool calls remain bounded.** Per-operation bounds, the endpoint turn deadline, total dispatch deadline, output limits, and maximum tool-turn count all apply. Reaching a bound returns the observed tool or dispatch fault rather than silently skipping an operation.

10. **Tool results are part of the provider disclosure.** Returning file content to a remote provider is an intentional consequence of selecting that provider and granting the workspace. Status identifies the endpoint authority and workspace semantics; it does not claim that the provider forgets returned data.

## Consequences

- Endpoint models can perform reviewed local file work without inheriting the host agent's entire tool surface.
- V1 endpoint workers cannot run tests or commands through a generic shell unless a later architecture explicitly accepts the resulting authority.
- Configuration remains useful for selecting a safe subset but cannot turn data into executable extension code.
- Workspace confinement remains a truthful claim because no offered endpoint tool bypasses it.
- Providers receive any local content returned by tools and remain outside cowork's confidentiality boundary.

## Confirmation

The decision is confirmed when a provider-supplied tool declaration is ignored, host MCP and dispatch tools are unreachable, `workspace=null` exposes no file tools, traversal and symlink escapes fail before effects, and no endpoint configuration can introduce a shell or executable.

## Provenance

Split from endpoint-tool and workspace-authority material previously carried in recut ADR 007, drawing from the faithful endpoint loop in original ADR 001 and the enforced endpoint-workspace distinction in original ADR 002.
