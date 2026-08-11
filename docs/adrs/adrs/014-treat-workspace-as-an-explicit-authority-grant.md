# ADR 014: Treat workspace as an explicit authority grant

## Status

Accepted — 2026-08-01

Amended — 2026-08-11. Clause 1 was updated for the workspace-union work: the
`workspace` argument became a three-branch union whose third shape,
`"provisioned"`, is the explicit provisioning request [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md)
clause 1 demands. A boolean `provision` argument existed for one day and was
removed — two arguments that could contradict each other were replaced by one
that cannot. Relative and `~` paths, previously undefined, are refused.

## Purpose

Define what it means to give a dispatch a workspace or explicitly run it without one on each transport.

## Context

“Workspace” was used in the original set to mean several different things: a current working directory for a CLI, a hard boundary for endpoint file tools, a worktree to provision, and a possible sandbox. Those are not equivalent.

V1 needs the secondary feature without implying confinement cowork does not provide or importing worktree lifecycle features that are outside scope.

## Decision

1. **Every dispatch makes an explicit workspace choice, from a closed three-branch union.** The MCP schema requires `workspace` and accepts exactly one of: `null` for unconfined execution; the reserved word `"provisioned"`, the explicit request for a cowork-created directory under [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md); or an absolute directory path beginning with `/` — a caller grant. The branches are disjoint by construction, so no value can carry two meanings and no second argument exists to contradict this one. Relative and `~` paths are refused, never expanded. Omission is invalid; unconfined authority is never an accidental default.

2. **The grant is resolved before work starts.** A path is expanded, canonicalised, opened as a directory, and recorded with its absolute path plus filesystem identity. Endpoint tools retain the directory handle; a CLI launch re-verifies the same identity immediately before changing directory. Failure ends the dispatch before a worker or endpoint request receives task content.

3. **For a CLI backend, a workspace is a current-working-directory grant only.** Cowork starts the worker there and records `workspace_semantics=cwd_only`. V1 does not prevent the same-UID worker from reading or writing elsewhere and does not call this a sandbox.

4. **For an unconfined CLI dispatch, cowork starts the worker in the MCP server's canonical startup directory and records `workspace=null` and `workspace_semantics=unconfined_same_uid`.** The worker retains whatever filesystem authority its process and its own sandbox permit.

5. **For an endpoint backend, a workspace controls cowork-owned local file tools.** The tool authority is the closed set in [ADR 010](010-limit-endpoint-workers-to-a-snapshotted-tool-authority.md); file operations are permitted only beneath the canonical workspace and report `workspace_semantics=tool_confined`.

6. **Endpoint path enforcement is operation-time, not string-prefix checking.** Each operation rejects absolute paths from the model, `..` traversal, and symlink or rename escapes by resolving against trusted directory handles and verifying the final object remains beneath the grant. A path that cannot be proven inside is refused.

7. **An endpoint dispatch with `workspace=null` receives no local filesystem tools.** It may still answer from the task and remote model knowledge. “Unconfined” in the public choice therefore means “no workspace grant”, not remote access to the whole machine.

8. **The tool set and workspace grant are snapshotted at dispatch start.** A worker cannot request a wider path during the run. A caller that needs a wider or different grant starts a new dispatch.

9. **`follow_up` inherits the predecessor's workspace identity and semantics.** Cowork reopens and verifies the same filesystem object before disclosing the follow-up task; a deleted, replaced, or inaccessible workspace refuses follow-up. V1 does not allow follow-up to widen or substitute authority. A different workspace requires a new `dispatch`.

10. **The grant is observable.** Dispatch and status identify the canonical path or `null`, transport-specific semantics, filesystem identity, and any refusal. Capability rows identify the semantics a backend can enforce but have no dispatch path to report. Task output is never used to infer whether a CLI stayed inside its starting directory.

11. **This record decides authority, not lifetime.** Whether cowork creates the directory and whether it removes it afterwards belong to [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md). A provisioned workspace receives exactly the authority described above and no more: provisioning a directory never widens what a dispatch may reach, and a caller-supplied workspace is never provisioned or torn down.

12. **Cowork does not manage repository state.** Branches, remotes, merges, and temporary clones belong to the caller. Creating and removing the directory itself is [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md)'s, and nothing more than that is claimed here.

## Consequences

- Callers make an explicit authority choice for every dispatch.
- CLI and endpoint workspaces have deliberately different enforcement semantics, which callers must handle.
- Endpoint models can work on local files without receiving unrestricted host tool access.
- A CLI worker may still escape its current directory because cowork v1 is not a sandbox.
- Worktree automation and cleanup are not hidden inside the core.

## Confirmation

The decision is confirmed when omitting the workspace field is rejected, an endpoint cannot traverse or symlink outside its grant, an endpoint with no workspace receives no file tools, and CLI status says `cwd_only` rather than claiming confinement.

## Provenance

Re-cut from workspace rules in original ADRs 001, 002, 003, 005, and 009. Provisioning and teardown are owned by [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md) and standing files by [ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md); this record decides authority only. Optional Seatbelt isolation is excluded from v1.
