# Adversarial Findings

## Summary
The plan is not ready to build as written. The most dangerous confirmed semantic delta is that the old relative workspace string `"provisioned"` is not newly refused: it is reinterpreted from “cowork cwd/provisioned” into “create a fresh cowork-owned workspace,” so a stale caller can execute in the wrong directory while still receiving a valid dispatch.

## Findings

### 1. [BUILD-BLOCKING] `"provisioned"` is a semantic takeover, not a relative-path refusal
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Before the change, call `dispatch` with `"workspace": "provisioned"` and no provisioning flag. After the change, send the same workspace string under the new schema.
- **Why it breaks:** This is a confirmed behavior change. Today every string becomes `.granted(path:)`, and relative paths are resolved against cowork's cwd; therefore `"provisioned"` means the relative directory `<cowork-cwd>/provisioned` (EVIDENCE.md:12). Under the plan, the exact same JSON string becomes `.provisioned` and causes a fresh directory under cowork's own workspace root (workspace-union-plan-v1.md:24-30). The plan says relative strings are newly refused (lines 48-52), but this one relative string is instead repurposed. A stale caller therefore does not fail closed; it succeeds with materially different filesystem ownership and location.
- **Suggested guard:** Treat this as an explicit migration hazard in the plan. Before implementation, audit every project-owned dispatch producer, fixture, replay/receipt, script, example, and dynamically constructed workspace value for the exact string `"provisioned"` as a path. Add a regression test documenting the semantic takeover. Because the frame is fixed, the guard is migration proof, not changing the token.

### 2. [BUILD-BLOCKING] Relative and tilde paths remain valid below the tool boundary
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** After the planned change, call the Dispatcher or workspace resolver directly with `.granted(path: "foo/bar")`, `.granted(path: ".")`, or `.granted(path: "~/x")`, bypassing `main.swift`.
- **Why it breaks:** This is confirmed from the supplied plan/evidence. The plan enforces absolute-path syntax only while decoding the tool argument (workspace-union-plan-v1.md:24-30), while `FileSystemWorkspaces.resolve` is otherwise left unchanged. Today that resolver expands `~` and resolves relative paths against cowork's cwd (EVIDENCE.md:12). Therefore the public/internal Dispatcher-side representation still admits states the new dispatch contract says are invalid. The frame also removes `provision` from the Dispatcher API, so treating the absolute-path rule as merely a JSON-schema concern leaves the two API layers with different contracts.
- **Suggested guard:** Enforce the invariant below the tool boundary as well. Prefer a validated absolute-path type, or make `FileSystemWorkspaces.resolve(.granted(...))` reject anything not beginning with `/` before tilde expansion. Add direct Dispatcher/resolver tests for `"foo/bar"`, `"."`, `"~/x"`, and `"~"`. Then audit all direct `.granted(path:)` and `Dispatcher.dispatch` call sites, not just JSON journeys.

### 3. [BUILD-BLOCKING] A leaked `.provisioned` currently fails open as “no workspace”
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Call `Workspaces.resolve(.provisioned)` after adding the new enum case.
- **Why it breaks:** Confirmed. The current resolver is `guard case .granted else return nil` (EVIDENCE.md:12). Once `.provisioned` exists, that guard maps both `.unconfined` and `.provisioned` to the same `nil` result. The plan itself identifies the intended invariant—`.provisioned` must be consumed inside `Dispatcher.dispatch` and never reach resolution (workspace-union-plan-v1.md:15-22)—but leaves the resolver capable of silently masking a violation. A future reorder or direct caller can therefore turn “cowork must provision a directory” into “perform no directory action.”
- **Suggested guard:** Yes: fail closed on `.provisioned`. Best is to make the state unrepresentable at the resolver boundary by separating `DispatchWorkspaceRequest` (`unconfined | provisioned | grantedAbsolute`) from the resolver's input (`unconfined | grantedAbsolute`). If the current type must remain, use an exhaustive switch where `.provisioned` throws an internal-invariant error rather than returning `nil`, and add a direct regression test. A process-crashing `preconditionFailure` is less desirable than a typed failure if the call can safely throw, but silent `nil` is the wrong behavior.

### 4. [BUILD-BLOCKING] The `oneOf` plan does not pin the JSON Schema type constraint that makes it valid
- **Severity:** High
- **Type:** missing validation
- **Trigger / Repro:** Implement the absolute-path branch literally as `{ "pattern": "^/" }` inside `oneOf`, without `"type": "string"`, then validate `workspace: null` or `workspace: false`.
- **Why it breaks:** Strong hypothesis from an underspecified plan, not a confirmed implementation bug. In JSON Schema, `pattern` constrains string instances; it does not by itself reject non-strings. A pattern-only branch can therefore vacuously match `null`, booleans, numbers, arrays, or objects. With `oneOf`, `null` can then match both the null branch and the pattern branch and be rejected for matching more than one branch; a boolean can match only the pattern branch and be accepted unexpectedly. The plan asserts branch disjointness (workspace-union-plan-v1.md:3-11) but does not spell out the branch schemas.
- **Suggested guard:** Specify the schema exactly: null branch `{ "type": "null" }`; provisioned branch `{ "type": "string", "enum": ["provisioned"] }` (or an equivalent exact string constraint); path branch `{ "type": "string", "pattern": "^/" }`. Add schema-level tests for `null`, `"provisioned"`, `"/tmp"`, `false`, `0`, `{}`, and `[]`.

### 5. [BUILD-BLOCKING] The no-shim migration lacks a test that the deleted `provision` key fails closed
- **Severity:** High
- **Type:** missing validation
- **Trigger / Repro:** Send the old valid request shape `{"workspace": null, "provision": true, ...}` after the change.
- **Why it breaks:** The runtime break is conditional on unknown-key handling, but the test gap is concrete. The plan removes `provision` from the schema and the `declared` set (workspace-union-plan-v1.md:24-30) and updates known fixtures (lines 71-75), but the red set never asserts that the legacy key is rejected before dispatch. If undeclared arguments are ever ignored, stripped, or validated after decode, this exact stale request becomes `workspace: null` and can run unconfined instead of provisioning—a dangerous silent downgrade. The supplied evidence does not show the unknown-key validator strongly enough to dismiss this.
- **Suggested guard:** Add a tool-level negative test for the old shape and assert all three: refusal, no spawn, and no directory/record side effect. Also test `{"workspace": "/abs", "provision": true}` so the no-shim rule is explicit for both old combinations. The correct post-change behavior is rejection, not ignoring `provision`.

### 6. [BUILD-BLOCKING] Endpoint + `"provisioned"` is not proven side-effect-free
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Dispatch to an endpoint/relayed backend with `"workspace": "provisioned"`.
- **Why it breaks:** Strong hypothesis; ordering cannot be confirmed from the supplied excerpt. The plan says the existing `guard case .unconfined` in `relayed()` will refuse `.provisioned` “for free” and adds a test for the refusal classification (workspace-union-plan-v1.md:32-37, 67-70). But provisioning itself is also moved to a `.provisioned` branch inside `Dispatcher.dispatch`. If that branch runs before control reaches `relayed()`, the request can allocate a fresh directory and only then refuse. Merely asserting `workspaceMeansNothingToAModel` does not prove the old “refused before side effect” safety property.
- **Suggested guard:** Add a dedicated endpoint + `"provisioned"` regression that asserts no provision call, no workspace-root mutation, no spawn, and no record. Put the endpoint workspace rejection structurally before any provisioning branch. If existing source proves this ordering already, cite the exact branch order in the plan and retain the no-side-effect test anyway.

### 7. [BUILD-BLOCKING] The inheritance proof ignores the separate `provisioned id`
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Start a provisioned dispatch, create a `follow_up`, persist/reload if supported, then exercise cancellation/teardown/sweep and inspect both records and the provisioned directory lifecycle.
- **Why it breaks:** The plan's argument is incomplete, not a confirmed runtime failure. It concludes inheritance is unchanged because records store an absolute `ResolvedWorkspace` and `follow_up` reconstructs `.granted` from that path (workspace-union-plan-v1.md:15-22). But the evidence states records contain two relevant pieces of state: `ResolvedWorkspace?` **plus an optional provisioned id** (EVIDENCE.md:12). The plan does not establish how that id is inherited, retained, or consumed after the Dispatcher signature changes. That field is exactly the kind of ownership metadata that can make sweep/teardown differ even when the path is identical.
- **Suggested guard:** Characterize the baseline before editing, then pin it. A regression should assert that a provisioned parent plus follow-up produces exactly the same record fields and ownership behavior as today, creates no second provisioned directory, and leaves teardown/sweep with the same single-owner/single-delete semantics. Do not assume what the child id should be; assert the existing correct behavior and preserve it.

### 8. [ADVISORY] `list workspace: "provisioned"` creates a silent false-negative trap
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** Successfully dispatch with `workspace: "provisioned"`, then call `list` with `workspace: "provisioned"` expecting to retrieve provisioned dispatches.
- **Why it breaks:** Confirmed behavior under the plan. `dispatch` gives `"provisioned"` a first-class workspace meaning, but `list` interprets every string as an exact recorded path; records contain the resolved absolute path, so the filter returns no matches (workspace-union-plan-v1.md:39-44). That may be internally coherent, but it is a public API footgun: the same field/value pair silently changes domain between tools, and the result “zero records” is indistinguishable from “no provisioned dispatch exists.”
- **Suggested guard:** Do not silently accept the reserved token in the list path filter. The smallest guard, without adding a new filtering feature, is to require list's string workspace filters to be absolute paths and reject `"provisioned"` with wording such as “list filters recorded absolute workspace paths; provisioned is a dispatch selection, not a stored path.” If product scope forbids even that validation change, document the mismatch explicitly and add a test that fixes the behavior in place.

### 9. [ADVISORY] Use one refusal contract; do not special-case `~`
- **Severity:** Low
- **Type:** other
- **Trigger / Repro:** Compare invalid strings such as `"foo/bar"`, `"~/x"`, `"~"`, `"Provisioned"`, and `" provisioned"`.
- **Why it breaks:** No runtime break is confirmed; this is a contract-quality issue. The plan proposes one replacement refusal string but asks whether `~` deserves special wording (workspace-union-plan-v1.md:67-70, 90-94). `~` is not a distinct semantic branch under the decided API—it is simply not an absolute path. Special-casing it creates two stable error contracts for the same invalid class and invites message drift. Conversely, a generic message that merely says “absolute path” can leave users wondering why a formerly accepted `~/x` stopped working.
- **Suggested guard:** Use one refusal message for every non-`/`, non-`"provisioned"` string, but make that single message explicit: for example, `dispatch needs workspace as null, "provisioned", or an absolute path beginning with "/"; relative and "~" paths are not expanded`. Centralize the text and assert that representative relative and tilde inputs receive the same message.

### 10. [ADVISORY] The red set does not pin requiredness or non-string rejection
- **Severity:** Medium
- **Type:** edge case
- **Trigger / Repro:** Omit `workspace` entirely, then separately send `workspace: false`, `0`, `{}`, or `[]`; also try `"~"`, `"~other/x"`, `" /tmp"`, `"\n/tmp"`, and a full-width slash such as `"／tmp"`.
- **Why it breaks:** The plan says `workspace` stays REQUIRED and lists several invalid strings, but its red set contains no explicit omission or non-string cases (workspace-union-plan-v1.md:24-30, 57-70). Required-vs-null is an explicit ADR-level distinction in the plan, so losing `required` during the schema rewrite is not a cosmetic bug. Non-string cases are also important because they expose the `oneOf` typing error in Finding 4. The additional string forms verify that validation is exact-prefix based and does not trim or Unicode-normalize into a different branch.
- **Suggested guard:** Add tool/schema tests for omitted workspace and each JSON type outside string/null. Add at least `"~"` and one whitespace-prefixed path to the string edge set. Acceptance cases should also include `"/"` and an ordinary absolute path so the boundary is tested from both sides.

## Survived
The lexical branch split for valid strings is sound at the decoder level: exact `"provisioned"` and strings beginning with `/` do not overlap, and the proposed tests for `"Provisioned"`, `"provisioned "`, empty string, `"foo/bar"`, `"~/x"`, and `"/abs/provisioned"` cover several obvious aliasing mistakes (workspace-union-plan-v1.md:67-70).

The plan correctly preserves the record representation as resolved workspace state rather than persisting the new enum case, so there is no evidence that stored records themselves need a schema migration solely because `.provisioned` was added (workspace-union-plan-v1.md:15-22). The unresolved issue is ownership metadata/inheritance, not enum serialization.

The existing provisioning failure-path tests are being migrated rather than discarded: occupied-name, fresh-before-spawn, status path, single-allocation, and rollback-without-hiding-cause remain represented in the red/green plan (workspace-union-plan-v1.md:59-63). That raises confidence that the successful provisioning branch and its rollback mechanics are not being casually rewritten.

## Confidence & Gaps
Confidence is high on Findings 1-3 and 8 because they follow directly from the supplied current decode/resolver behavior and the planned branch mapping. Findings 4-7 identify build-blocking proof gaps where the supplied evidence is insufficient to confirm the final runtime behavior; each gives the exact implementation or test evidence needed to close the gap.

I could not inspect the actual `main.swift`, `Dispatcher`, `FileSystemWorkspaces`, `DispatchRecord`, `follow_up`, unknown-argument validation, generated tool schema, list filter implementation, or workspace-root/sweep code. To go deeper, provide those source ranges or the repository snapshot. In particular, exact source would let me confirm: the generated `oneOf` shape; whether unknown keys are rejected before dispatch; whether endpoint refusal precedes provisioning; the exact `workspaceMeansNothingToAModel` prose; how `provisioned id` propagates through follow-up records; and whether any exhaustive `switch Workspace` sites fail to compile after adding the case.

On open question (1): **yes, `.provisioned` must fail closed if it reaches `Workspaces.resolve`; preferably make that state unrepresentable there rather than silently returning `nil`.**

On open question (2): **use one refusal message for all invalid strings, including `~`, but make the single message state that relative and tilde paths are not expanded. Do not create a `~`-only error branch.**

On open question (3): **the plan misses three caller risks:** the old relative literal `"provisioned"` is reinterpreted instead of refused; direct Dispatcher/resolver callers can still submit relative/tilde `.granted` values unless the invariant moves below the tool boundary; and stale old-shape JSON containing `provision` needs an explicit fail-closed migration test. The supplied “receipts/journeys grep” is not enough evidence to rule these out across all project-owned callers.

**Verdict: NO-BUILD.**
