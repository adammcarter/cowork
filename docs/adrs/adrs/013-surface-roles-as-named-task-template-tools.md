# ADR 013: Surface roles as named task-template tools

## Status

Accepted — 2026-08-01

## Purpose

Represent each role as a validated task template that appears as its own MCP tool and mechanically starts one ordinary dispatch.

## Context

Raw `dispatch` is flexible but makes callers repeatedly reconstruct common task shapes such as review, planning, or implementation. Roles should make those shapes discoverable and repeatable without creating a workflow engine or allowing template data to gain executable authority.

A role tool also sits in the orchestrator's prompt surface, so its origin, stability, and ability to shadow another tool must be explicit.

## Decision

1. **A role is data, not code.** It contains a stable name, description, task template, declared slots, its own standing prose, and metadata version. It contains no executable, backend, credential, environment, profile, workspace path, timeout, teardown hook, or nested dispatch plan.

2. **Each role becomes one additive MCP tool.** Global roles use the `role_<name>` namespace. Explicitly trusted project roles use `project_role_<name>`. Neither can remove, rename, reshape, or shadow a core tool or a role from another origin.

3. **The role tool still requires the dispatch choices.** In addition to its declared slots it accepts an explicit backend, a required nullable workspace, and the optional interactive flag governed by the core `dispatch` contract. A role never chooses a worker, widens authority, or escapes the active profile.

4. **Slots are declared and closed.** Each slot has a name, description, required/optional status, and text type. Undeclared inputs and a catch-all “extra instructions” field are refused. A role may declare a free-text slot when that is genuinely its named purpose, but it may not accept arbitrary unknown keys.

5. **Rendering is deterministic.** Given the role snapshot and slot values, cowork performs only documented placeholder substitution and escaping. It does not paraphrase, improve, summarise, or add its own prose.

6. **The rendered task is inspectable.** A role invocation returns the dispatch ID, role origin, role digest, and exact rendered task. The dispatch record stores the role name and digest so later status can identify what template produced it without relying on the file still being unchanged.

7. **Roles are snapshotted per project context, and are stable within it.** The station may host several different role-tool surfaces at once; no request drifts between them, and no context's roles are visible to another. Within a context the snapshot is taken with that context's configuration and does not change while it is live: `tools/list` and later invocation use the same parsed role object for the life of that MCP server under [ADR 005](005-load-configuration-as-a-strict-immutable-snapshot.md). Editing a role requires restart; an edit cannot silently change a tool between discovery and call.

8. **Project roles require explicit user trust.** Their directory and canonical project path must be enabled in global configuration as [ADR 004](004-bound-configuration-authority-by-origin.md) requires. Their origin appears in the tool description and result.

9. **A role expands to exactly one dispatch.** Multi-worker reviews, fleets, retries, or staged workflows remain caller patterns outside cowork v1.

10. **Role validation fails closed.** Duplicate names, missing slots, unresolved placeholders, recursive substitution, invalid tool names, oversized templates, and unknown fields prevent the role from being exposed.

**Clause 1 was amended on 2026-08-13, and this is the record of it.** It originally forbade a role a *standing instruction*. It no longer does. Every other item on that list stays forbidden, and clauses 2 to 10 are unchanged.

**Why this one item and not the others.** Everything else clause 1 names chooses a *worker* or an *authority* — an executable, a backend, a credential, an environment, a profile, a workspace, a timeout, a teardown hook, a nested dispatch. A role that could name one would be selecting the thing clause 3 says the orchestrator selects. Standing prose is not like them: it selects nothing, and it is the only item on the list a role may need in order to be itself.

**A template body applies once; standing applies on every turn.** That is the whole of it. A role whose purpose *is* a set of operating rules — re-read the plan file before each step, never work from memory of it, tick and commit in the same action — could state those rules in its template and then watch them fall out of the worker's context as the conversation grew. The rules would be gone at exactly the point they were written to survive. Under the original clause 1 such a role was not expressible at all, and the shipped role directory contained one that could not be served.

**The prohibition's real risk is answered by disclosure rather than absence.** It existed so a role's author could not put instructions in front of a worker that the dispatcher never saw. So the rendered standing is returned in the invocation reply before the work runs, beside the role's name, origin and digest — which already ride on the dispatch record. What the author wrote is inspectable; what it does is not hidden.

**This also resolves a contradiction rather than creating one.** [ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md) clause 9 already said *"A role may carry standing prose as part of its template"*. Clause 1 said it may not. The records disagreed, and this is the side that moves.

**A role's standing and a caller's standing are never merged.** Where a role declares standing, the role tool does not advertise a `standing` argument, and a call that sends one anyway is refused by name. Two sets of every-turn rules can contradict each other, and no reading of a concatenation says which one binds; taking one silently drops a rule somebody believes is in force. Cowork refuses the ambiguity, exactly as it refuses a workspace it cannot read and a slot nobody filled.

**A role's standing is subject to every rule in ADR 025**, including verbatim delivery, the refusal of a backend with no mechanism, the byte ceiling, and refusal rather than truncation. It is substituted with the caller's slot values by the same single pass that renders the template, so a placeholder in standing that names no declared slot prevents the role from being exposed at all under clause 10.

## Consequences

- Common task structures become discoverable in the MCP tool list and are applied consistently.
- The orchestrator still chooses the backend and workspace, preserving cowork's neutrality.
- Project-specific templates are possible without silent prompt injection or shadowing.
- Role edits require a server restart, which trades convenience for a stable advertised contract.
- Large role sets enlarge the tool list and should be curated by the user.

## Confirmation

The decision holds when deleting all role files leaves the complete core tool contract, a role cannot start more than one dispatch or choose its backend, a changed role does not affect an already advertised tool until restart, and the caller can inspect the exact rendered task.

The amendment holds when a role file declaring `standing` is served rather than refused; its prose reaches the worker verbatim and is returned to the caller before the work runs; a role file declaring any other item clause 1 forbids is still refused by name; a role tool that carries its own standing does not advertise a `standing` argument and refuses one by name if it is sent; and a slot named `standing` is still refused.

## Provenance

Re-cut from the role-as-data, one-tool-per-role, slot, inspectability, and origin decisions in original ADR 002. Fleet material is intentionally excluded from v1.
