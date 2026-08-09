# Adversarial Findings

## Summary
**No build on v4.** `model_args` is a much safer shape than token-in-`args`, but two High-severity identity problems remain: legacy route re-derivation is still run against mutable current configuration, and reusing `.model(provider:, model:)` for CLI makes profile authority transport-blind. The weakest implementation seam after those are fixed is `model_args` placement: the new array has a fixed late argv position, while the supplied evidence does not establish that every intended harness accepts its model option there.

## Findings

### 1. Pre-slice re-derivation still silently retargets when configuration changed
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Under a pre-slice binary:
  1. Configure `[cli."zen/big-pickle"]` and no `[provider.zen]`.
  2. Dispatch `zen/big-pickle`; exact CLI wins under the historical grammar and the old record is written with no route field.
  3. Later delete `[cli."zen/big-pickle"]` and add `[provider.zen]`.
  4. Upgrade to v4 and `follow_up` the old record.
- **Why it breaks:** v4 correctly says an old missing-route record should be interpreted under the grammar that existed when it was written: exact CLI first, otherwise provider/model. But **grammar is not enough to reproduce a historical resolution when the grammar consults mutable configuration**. Re-running that old algorithm against today's configuration sees no exact row, sees the newly-added provider, and returns `provider(zen, big-pickle)`. The historical launch was exact CLI. The continuation is therefore silently retargeted to a different transport/backend — exactly the class of failure the persisted route was introduced to prevent.

  The version gate does not help: the record genuinely is old and genuinely is allowed into the legacy branch. The mistake is treating "old grammar + current config" as historical evidence. It is reconstruction.

  This break does not depend on whether there was some even older record version before provider routing shipped. That history question remains open, but v4 is already wrong even if every version admitted to the legacy branch had provider routing.
- **Suggested guard:** An absent route on an old record must not be re-derived from current configuration unless the result is provable without mutable config. At minimum:
  - selector with no slash: historical provider/model was impossible, so exact CLI is established;
  - selector with slash: exact CLI vs provider is potentially ambiguous because historical row/provider membership is gone. Use another immutable persisted discriminator if one already exists; otherwise refuse follow-up rather than guess.

  If the record contains other old fields that uniquely distinguish provider launches from CLI launches, use those — but that evidence is not supplied here. Add the exact regression above: old exact slash-row record, delete row, add provider, upgrade, follow-up must **not** become provider.

  Separately, to prove the proposed version boundary itself is valid, inspect the record-version history and identify the first version that could write provider routes. If versions admitted by the fallback predate provider support, the fallback needs version-specific historical grammars rather than one generic "pre-slice" grammar.

### 2. Reusing `.model(provider:, model:)` lets profile authority jump from endpoint to CLI
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** At T1:
  ```text
  profile contains .model(provider: "zen", model: "big-pickle")
  configuration contains [provider.zen]
  ```
  The profile author has authorized that endpoint model.

  At T2, without changing the profile:
  1. remove `[provider.zen]`;
  2. add a model-aware `[cli.zen]` pointing at an arbitrary executable;
  3. dispatch `zen/big-pickle`.

  Under v4, the same `.model(provider: "zen", model: "big-pickle")` identity authorizes the new model-CLI route.
- **Why it breaks:** v4 fixed the wildcard problem by saying model-CLI and endpoint routes share the existing `.model(provider:, model:)` profile identity. That removes per-row wildcarding, but it also removes **transport/backend identity** from the authorization decision. A profile entry that originally admitted one endpoint backend now admits a later CLI backend with the same textual base name and model, even though the profile was never revisited.

  That recreates the enum's own forbidden property in a different dimension: a backend added later joins a profile nobody reviewed. The load-time provider/CLI collision does not prevent this because the two backends need not coexist; sequential replacement is enough.

  This is more than naming discomfort. Endpoint dispatch and launching a user-configured executable are different execution paths with different trust and side-effect surfaces. Persisted route prevents an *existing record* from retargeting, but the project profile still silently grants authority to the replacement for future dispatches.
- **Suggested guard:** Profile identity must retain transport/backend kind:
  ```text
  .model(provider: "zen", model: "big-pickle")   // endpoint
  .cliModel(row: "zen", model: "big-pickle")     // CLI
  ```
  Exact spelling is secondary; the authorization identity needs the route kind. If you intentionally want model permission to survive a transport swap, then that is a new profile invariant and the existing "a backend added later cannot join without review" rationale must be narrowed explicitly.

  The refusal path should also distinguish **configured but not permitted by the active profile** from **no such backend**. For a model-aware `[cli.zen]` with only `.cli("zen")` selected, `zen/big-pickle` should say that the model-qualified route exists but is not visible under the active profile, ideally naming the required model identity. "No such backend" would be a wrong diagnosis and send the user to config rather than profile policy.

### 3. Fixed append-only `model_args` cannot represent every valid CLI argv grammar
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** A CLI accepts:
  ```text
  tool run -m MODEL TASK
  ```
  but, like many positional parsers, stops option parsing once `TASK` begins and therefore treats:
  ```text
  tool run TASK -m MODEL
  ```
  as task data / extra positionals rather than a model option. Configure:
  ```toml
  args       = ["run", "{task}"]
  model_args = ["-m", "{model}"]
  ```
  v4's fixed append rule can produce only the second ordering.
- **Why it breaks:** Moving model selection into its own array solves the legacy-token and capability-declaration problems, but it also removes a degree of freedom the old static rows had: the model flag could previously sit **anywhere** in `args`. v4 says `model_args` is appended after `args` because the other conditional arrays follow an append contract. That means a dynamic model cannot be expressed for a harness whose grammar requires the model option before a positional task or before some other boundary in base `args`.

  The design's own example changes shape from the earlier measured spelling `opencode run -m ...` to `opencode run {task} -m ...`. The supplied spike proves spaces/slashes survive as one argv element and proves Codex's `-m` spelling, but it does **not** prove this new relative order is accepted by OpenCode, OMLX, or every target row. So the generic expressiveness break is confirmed; whether it breaks one of the three intended real harnesses is not established by the supplied evidence.
- **Suggested guard:** Before locking the config shape, run the real-binary acceptance tests for the exact **final argv order** on every row this slice intends to collapse. If all intended harnesses accept the late model option, the slice is buildable with a documented limitation for other CLIs.

  If cowork intends model-aware CLI rows to remain general rather than harness-specific, fixed append is too restrictive. You need a declarative insertion point that does not reintroduce token-detection ambiguity — for example an argv-fragment slot in the base invocation template — or a more general ordered composition model. Do not solve this by inferring agent/harness behavior.

### 4. A session launch is an alternate launch path and must consume the same persisted model
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** Configure a model-aware CLI row with both:
  ```toml
  model_args = ["-m", "{model}"]

  [cli.zen.session]
  # session-specific launch/messageability configuration with its own args
  ```
  Dispatch `zen/big-pickle` through the interactive/messageable/session path.
- **Why it breaks:** v4 makes the presence of `model_args` an unconditional declaration that this CLI route consumes a dispatch-time model. If a session block causes the process to be launched from a separate argv array or bypasses the ordinary invocation builder, then accepting `modelCLI(zen, big-pickle)` while omitting `model_args` from the session bootstrap launches a worker whose model is not established. That is the same structural failure round 2 found with conditional `workspace_args`, just at a second process-construction path.

  Conversely, copying `{model}` into a session-specific args array would create two competing model carriers and reopen the question of which surface establishes the capability. The clean contract is that **the row owns one `model_args` fragment and every launch path for that row composes it exactly once from the persisted route model**.

  The supplied files do not define the `[cli.*.session]` schema or whether session args replace, prepend, or append to the normal row invocation. Therefore this is a strong specification-gap hypothesis, not a confirmed current-code defect.
- **Suggested guard:** State and test the invariant explicitly:
  - `model_args` belongs to the CLI row, not to one launch mode;
  - initial one-shot launch, interactive/session bootstrap, restart, resume, and follow-up all receive the same persisted model fragment exactly once whenever they spawn the model-bearing worker;
  - a session block must not declare its own `{model}` carrier;
  - if the session architecture cannot compose the row's `model_args`, reject `model_args + session` at load rather than silently running a default model.

  The decisive test is a model-aware session row where the worker exposes which model it actually started with; dispatch, restart, and follow-up must all report/use the same persisted model.

## Survived
- **`model_args` as a declaration surface is a substantial improvement and survives the prior attacks.** `{model}` can remain literal everywhere else, so legacy rows do not silently become model-aware and no escape grammar is needed. The load-time rule "declared `model_args` must contain `{model}`" is consistent with the existing `resume_args`/`standing_args` pattern.
- **`model_args` is an acceptable name.** Within a config already using `workspace_args`, `resume_args`, and `standing_args`, it reads consistently as "the argv fragment associated with model delivery." A name such as `model_select_args` might be more explicit in isolation, but the current name is not ambiguous enough to create a correctness problem.
- **The current-version absent-route refusal survives.** If the schema/version says route must be present and it is absent, treating that as damage rather than historical absence is the correct fail-closed behavior. The break is only the old-version reconstruction branch.
- **Hostile model rendering is now at the right abstraction boundary.** Routing the model through the same escaping policy as other caller-controlled values on `list`, `status`, `capabilities`, and refusal text closes the new forgery surface, assuming those existing escapers are themselves correct.
- **Profile rejection itself should be explicit, not silent.** A model-aware CLI row can remain visible as configured capability while a particular `zen/model` route is masked by profile policy, but the refusal must say "not permitted by active profile" rather than collapse visibility into nonexistence.
- **`model_args` need not appear in a session-specific args array.** In fact, duplicating it there would be the wrong shape. One row-level carrier should be composed into every relevant launch path from the persisted route/model.

## Confidence & Gaps
Finding 1 is a confirmed design break from the supplied resolver semantics; it does not require repository access. The exact best migration guard depends on what other immutable fields old records already persist. The record type/encoder and a few historical fixtures would show whether legacy provider-vs-exact-CLI can be established without current configuration.

Finding 2 is also a direct consequence of the stated profile semantics. If profiles are intentionally permissions over a transport-independent logical `name/model` identity, then the design must say that and retire the "new backend cannot join without profile review" invariant for transport substitutions. As written, both cannot be true.

Finding 3 needs the real harnesses to determine whether it is merely a documented general limitation or an immediate implementation blocker for OpenCode/OMLX/Codex. The supplied evidence does not establish late-flag ordering, so the **single weakest seam I would put the next failing test on is the exact final argv order produced by `args + model_args` against the real OpenCode row with a positional task**. That test directly validates the biggest new structural choice in v4.

Finding 4 needs the session schema and process-launch code to confirm whether session bootstrap already shares the ordinary invocation composition path. If it does, the finding collapses to a regression test; if it does not, `model_args + session` needs either explicit composition or a load-time refusal.
