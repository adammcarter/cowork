# ADR 027: Provision and tear down dispatch worktrees

## Status

Accepted — 2026-08-01

## Purpose

Let a caller give a dispatch a freshly provisioned working directory and declare a teardown command, with a settlement rule that never destroys unresolved evidence.

## Context

Concurrent workers cannot verify anything while sharing one directory: two dispatches editing the same tree produce results neither can attribute. Giving each dispatch its own working copy is what makes parallel work observable, and callers already ask cowork to do this rather than scripting it around every dispatch.

Teardown is where this gets dangerous. A directory is removed once and the removal cannot be inspected afterwards, so the rule for *when* has to be decided rather than inherited. Two failures found in the shipping build define the boundaries: teardown was decided for only some terminal states, leaving the rest undefined; and a record write that failed after a successful spawn ran teardown against a directory a live worker was still using.

Provisioning also fails. A dispatch that is refused before it starts must not leave a directory behind, because a caller who sees a refusal does not go looking for one.

## Decision

1. **Provisioning is an explicit caller request, never implied by a workspace grant.** [ADR 014](014-treat-workspace-as-an-explicit-authority-grant.md) decides what authority a workspace confers. This record decides only whether cowork creates and removes one. A workspace the caller supplies is never provisioned and never torn down.

2. **A provisioned workspace is one dispatch's alone.** Cowork does not hand the same provisioned directory to two dispatches, and does not reuse a directory left by an earlier one. A directory already present at a chosen location is a refusal, not something to adopt and reset.

3. **Teardown is a declared command, run by the supervisor.** The caller supplies it with the dispatch. Cowork runs it as data under the argv rules of [ADR 007](007-configure-cli-workers-with-declarative-descriptors.md), never through a shell, and never authors or edits it.

4. **Teardown has a decided answer for every terminal state, not some of them.** The default runs teardown on `succeeded` only. `failed`, `cancelled`, `needs_input`, `blocked`, and any timeout ending keep the directory, because each is a state a person may need to inspect. A caller may widen this, and the widened set is recorded with the dispatch.

5. **Teardown never runs while the worker may still be alive.** It runs after the dispatch reaches a terminal state under [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) and after containment has been attempted under [ADR 022](022-bind-local-worker-processes-to-the-orchestrator-lifetime.md). A `fault` or `unchecked` containment result suppresses teardown: cowork does not delete a directory it cannot prove is idle.

6. **A failure after spawn is not a failure to spawn.** Where the dispatch has a live worker, an error in cowork's own bookkeeping never triggers teardown and never reports a launch failure. The caller receives the dispatch identifier and the directory survives.

7. **Failed provisioning leaves nothing behind.** A dispatch refused before the worker starts removes any directory it had already created, and the refusal names provisioning as the cause.

8. **Teardown failure is reported, never swallowed.** A non-zero teardown is recorded as its own settlement fact with its diagnostics. It does not change the worker's outcome, and it is not collapsed into success.

9. **Teardown is not allowed to erase unresolved evidence.** Retained output, an unreadable ending, or an unsettled containment result each hold the directory, consistent with [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md) and [ADR 021](021-persist-dispatch-state-on-the-filesystem-without-a-daemon.md).

10. **Provisioning and teardown are dispatch arguments, not public tools.** The ten core tools of [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) are unchanged.

11. **Cowork provisions working directories and nothing else.** It does not manage branches, remotes, merges, or repository state beyond creating and removing the directory the caller asked for.

## Consequences

- Concurrent dispatches can be verified independently, which is what makes a fleet's results attributable.
- A directory survives every ending a person might want to inspect, so disk is reclaimed less eagerly than a delete-always rule would.
- A containment fault leaves a directory behind on purpose; that is the safe direction.
- Cowork runs a caller-supplied command, whose argv construction is subject to the same injection rules as any other.
- The default set can be widened, so the recorded set must be read rather than assumed.

## Confirmation

The decision is confirmed when a `succeeded` dispatch's directory is gone and a `failed`, `cancelled`, `needs_input`, `blocked`, and timed-out dispatch each keep theirs; a containment result of `fault` or `unchecked` leaves the directory in place; a record write failed deliberately after a successful spawn leaves both the worker and its directory alive and returns an identifier; a dispatch refused during provisioning leaves no directory; and a teardown command that exits non-zero is reported without altering the worker's outcome.

## Provenance

Re-cut from the worktree and `on_terminal` material in original ADRs 002 and 005, together with the post-spawn teardown defect and the three-of-six terminal-state gap found while hardening the shipping build. The recut package excluded the subject entirely; it is restored here with the settlement rule made total.
