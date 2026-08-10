# Adversarial Findings — workspace union plan v2, round 2

## Summary
Plan v2 closes the round-1 blockers. Preference: delete `expandingTildeInPath`
entirely once the absolute-path guard exists; retaining unreachable expansion
code only preserves a misleading latent behavior. **Verdict: BUILD.**

## Findings

### 1. [ADVISORY] Direct-caller reachability is the only remaining proof gap
- Severity: Low · Type: other
- Trigger: an existing project-owned caller directly invoking
  `FileSystemWorkspaces.resolve(.granted(path: "~/x"))` or another relative
  path, bypassing `dispatch` and `follow_up`.
- v2 proves the two named runtime paths are safe, but the supplied evidence
  did not show an exhaustive search proving there are no other current direct
  callers of the public CoworkKit resolver. If one exists, v2 intentionally
  changes its behavior from expansion/resolution to `Unusable.notAbsolute`.
- Guard: one final repo-wide audit of direct `resolve(...)`,
  `.granted(path:)`, and `Dispatcher.dispatch(...)` call sites. If all
  current project-owned paths are absolute, close this. This does NOT
  justify retaining tilde expansion.

## Survived
- `.provisioned` cannot silently collapse to unconfined (exhaustive resolve,
  typed throw on leak).
- The schema's three branches are disjoint because every branch is typed,
  with omission and non-string tests.
- Stale `provision` requests fail at the undeclared-key gate before side
  effects.
- Endpoint routing returns through `relayed()` before the CLI provisioning
  branch, no-side-effect property pinned.
- Follow-up inheritance characterized at the ownership-record level.
- The `"provisioned"` takeover audited against current callers and made
  contractual.
- `list` refuses the one newly ambiguous reserved token.

On the tilde question: delete the expansion. With `notAbsolute` checked
first, no accepted input can begin with `~`, so expansion is dead code, and
keeping it invites a reorder that restores environment-dependent semantics.
A future caller wanting shell-style `~` expands it at its own boundary.

**Verdict: BUILD.** (Round 2 returned one advisory and no design change —
the round-stop condition is met at two rounds.)
