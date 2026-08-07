# Adversarial Findings

## Summary
**NO-BUILD.** The Round 2 carrier and truthfulness breaks are closed, but v3 still contains one active fixed-path residue: it says a `standing_args` carrier lives only under cowork's records root, while `capabilities` and the refusal table still claim that standing may require a workspace. That can make cowork refuse with a reason the design itself establishes is false.

## Findings

### 1. `cli.standing-needs-workspace` is now a false capability/refusal
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** Configure a CLI row with both `standing_file` and `standing_args`, using the shipped-style `standing_file = "{workspace}/.cowork-standing.md"`. Dispatch standing prose with an `unconfined` workspace.
- **Why it breaks:** V3 explicitly changes the operative carrier rule: with `standing_file + standing_args`, cowork chooses `<records>/<id>/` outside the repository, and the declared flag points the worker there; `standing_file` alone is the excluded fixed-path branch. It further says the shipped `{workspace}` anchor exists for that excluded fixed-path case. But the capability table still advertises `cli.standing-needs-workspace` for a `{workspace}`-anchored file, and the refusal table still says an unconfined dispatch is refused because “a path with nowhere to live is not a path.” Under v3, that path *does* have somewhere to live: cowork's records root. So the refusal is not merely conservative; its stated reason is false, directly violating the invariant that cowork never states what it has not established. This is a **defect in the design**, not a preference. The same excision should remove the now-dead `standing.offered` wording that still lists “the agent's own config is what reads it”; that branch is unreachable if the new gate is obeyed, so it is not a second break, but leaving it in the normative vocabulary invites the excluded mechanism back into implementation.
- **Suggested guard:** Fully excise workspace/fixed-config semantics from this bite. For CLI standing, capability is simply: `standing=true` iff the row has the cowork-operated `standing_file + standing_args` mechanism; the carrier path is under verified records storage; no `cli.standing-needs-workspace` capability or workspace-based refusal exists. Retained CLI evidence should have only the argv-offered variant. Add a red test: `standing_args` backend + `workspace=unconfined` must reach carrier creation under `<records>/<id>/` rather than refusing for workspace absence.

## Survived
The two Round 2 findings are closed by the revised carrier model. The fixed-path branch is explicitly excluded; rows whose only pointer would live in external agent configuration now report `standing=false` and refuse standing prose, so cowork no longer claims that external binding exists. The active CLI carrier is records-root-only, and “outside the repository” is defined as a resolved-filesystem fact rather than a lexical path test. The exclusive-create, durable stale-carrier reconciliation, identity-scoped cleanup, and `standing.load=unverified` evidence model also remain intact.

## Confidence & Gaps
No implementation code was supplied, so I could not verify that the filesystem operations actually realize the spec's resolved-location and identity-scoped requirements. Once the stale workspace capability/refusal is removed, the design-level attack surface supplied here has no other load-bearing first-bite break I can confirm.
