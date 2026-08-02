# ADR 013: Surface roles as named task-template tools

## Status

Accepted — 2026-08-01

## Purpose

Represent each role as a validated task template that appears as its own MCP tool and mechanically starts one ordinary dispatch.

## Context

Raw `dispatch` is flexible but makes callers repeatedly reconstruct common task shapes such as review, planning, or implementation. Roles should make those shapes discoverable and repeatable without creating a workflow engine or allowing template data to gain executable authority.

A role tool also sits in the orchestrator's prompt surface, so its origin, stability, and ability to shadow another tool must be explicit.

## Decision

1. **A role is data, not code.** It contains a stable name, description, task template, declared slots, and metadata version. It contains no executable, backend, credential, environment, profile, workspace path, timeout, standing instruction, teardown hook, or nested dispatch plan.

2. **Each role becomes one additive MCP tool.** Global roles use the `role_<name>` namespace. Explicitly trusted project roles use `project_role_<name>`. Neither can remove, rename, reshape, or shadow a core tool or a role from another origin.

3. **The role tool still requires the dispatch choices.** In addition to its declared slots it accepts an explicit backend, a required nullable workspace, and the optional interactive flag governed by the core `dispatch` contract. A role never chooses a worker, widens authority, or escapes the active profile.

4. **Slots are declared and closed.** Each slot has a name, description, required/optional status, and text type. Undeclared inputs and a catch-all “extra instructions” field are refused. A role may declare a free-text slot when that is genuinely its named purpose, but it may not accept arbitrary unknown keys.

5. **Rendering is deterministic.** Given the role snapshot and slot values, cowork performs only documented placeholder substitution and escaping. It does not paraphrase, improve, summarise, or add its own prose.

6. **The rendered task is inspectable.** A role invocation returns the dispatch ID, role origin, role digest, and exact rendered task. The dispatch record stores the role name and digest so later status can identify what template produced it without relying on the file still being unchanged.

7. **Roles are snapshotted per project context, and are stable within it.** The station may host several different role-tool surfaces at once; no request drifts between them, and no context's roles are visible to another. Within a context the snapshot is taken with that context's configuration and does not change while it is live: `tools/list` and later invocation use the same parsed role object for the life of that MCP server under [ADR 005](005-load-configuration-as-a-strict-immutable-snapshot.md). Editing a role requires restart; an edit cannot silently change a tool between discovery and call.

8. **Project roles require explicit user trust.** Their directory and canonical project path must be enabled in global configuration as [ADR 004](004-bound-configuration-authority-by-origin.md) requires. Their origin appears in the tool description and result.

9. **A role expands to exactly one dispatch.** Multi-worker reviews, fleets, retries, or staged workflows remain caller patterns outside cowork v1.

10. **Role validation fails closed.** Duplicate names, missing slots, unresolved placeholders, recursive substitution, invalid tool names, oversized templates, and unknown fields prevent the role from being exposed.

## Consequences

- Common task structures become discoverable in the MCP tool list and are applied consistently.
- The orchestrator still chooses the backend and workspace, preserving cowork's neutrality.
- Project-specific templates are possible without silent prompt injection or shadowing.
- Role edits require a server restart, which trades convenience for a stable advertised contract.
- Large role sets enlarge the tool list and should be curated by the user.

## Confirmation

The decision holds when deleting all role files leaves the complete core tool contract, a role cannot start more than one dispatch or choose its backend, a changed role does not affect an already advertised tool until restart, and the caller can inspect the exact rendered task.

## Provenance

Re-cut from the role-as-data, one-tool-per-role, slot, inspectability, and origin decisions in original ADR 002. Fleet material is intentionally excluded from v1.
