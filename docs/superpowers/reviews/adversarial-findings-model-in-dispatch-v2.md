# Adversarial Findings

## Summary
**No build on v2.** The load-time collision rule survives attack, but the design still does not make the dispatch-time model part of the persisted dispatch identity; without that, `follow_up`/resume cannot prove they are continuing the model that actually launched. The next most dangerous gap is that “model-aware” is still underspecified: it must not be inferred from `{model}` occurring in any arbitrary or conditional row field.

## Findings

### 1. A model-CLI dispatch cannot be resumed truthfully unless the model is persisted
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Dispatch `zen/big-pickle`, let it produce a persisted record, then later invoke `follow_up` or any resume operation using only that record/dispatch ID. Assume the record stores the base CLI row (`zen`) but not the resolved model (`big-pickle`).
- **Why it breaks:** v2 makes the model part of the resolved route (`modelCLI(row, model: x)`) but stops at launch-time routing. The model is not merely an input needed to build the first argv; it is part of the identity of what was dispatched. Once the original request is gone, a record that only says “row zen” cannot reconstruct `opencode/big-pickle`. A later operation has only bad choices: omit `{model}`, leave it literal, let the worker choose a default, ask the caller again, or re-derive from some mutable/current name or configuration. The first three can continue a different model; asking again lets a follow-up silently change the original dispatch; re-resolution can change meaning when configuration changes. Any of those breaks the repo invariant that cowork never states what it has not established. It also makes two records launched as `zen/a` and `zen/b` observationally identical in `list`/`status` if those surfaces only show the row.

  Persisting only the original selector string is not a sufficient substitute. v2 explicitly preserves exact CLI row names containing `/` (`[cli."a/b"]`), so slash syntax cannot later be used as a trustworthy record decoder. Nor should a historical record be re-resolved against current configuration: the whole reason v2 moved the CLI/provider collision to load time was that adding configuration must not silently retarget an existing selector.

  There is also a migration trap. If the new record schema adds `model` and attempts to populate old records by splitting a stored backend string on `/`, an old exact CLI record named `a/b` can be rewritten as row `a`, model `b` even though v2's resolver says the historical launch was exact CLI with `model: nil`. The supplied design does not describe the existing record schema, so that migration break is a strong hypothesis rather than a confirmed current implementation defect.
- **Suggested guard:** Persist the resolved model as immutable dispatch data at initial resolution, alongside enough route/backend-kind information to distinguish `exactCLI`, `provider`, and `modelCLI` without re-parsing the selector. `follow_up` and resume inherit that stored model automatically; changing model is a new dispatch unless a separate feature explicitly defines otherwise. `list` and `status` must surface it, either as separate `backend`/`model` fields or an unambiguous rendered selector plus route kind. Make the new record field backward-compatible (`nil` for legacy static CLI records) and never infer a model from `/` alone when migrating old records. Add a test: dispatch `zen/a` and `zen/b`, persist both, reload the process/configuration, and prove follow-up on each uses its own original model and that list/status distinguish them.

### 2. “Model-aware” cannot mean “`{model}` appears anywhere in the row”
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Configure a row whose base `args` contains no model token but a conditional argv fragment does:
  ```toml
  [cli.zen]
  executable = "/path/to/worker"
  args = ["run", "{task}"]
  workspace_args = ["--workspace", "{workspace}", "--model", "{model}"]
  ```
  Then dispatch `zen/big-pickle` without a workspace. The same class exists if `{model}` appears only in `standing_args`, or only in `resume_args` for the initial launch.
- **Why it breaks:** v2 says `modelCLI(row, model: x)` is a CLI row “whose argv declares `{model}`” and the load-time collision rule applies to a “`{model}`-bearing” row, but it does not define which argv set establishes that capability. If any token occurrence anywhere makes the row model-aware, a conditional field can create a route that accepts a caller-supplied model on a launch path where no rendered argument consumes that model. The worker can then run its default/baked-in model while cowork accepted `zen/big-pickle`: exactly refusal #2 in a different form.

  `resume_args` is worse as a capability source: it is not part of the initial dispatch at all. A row cannot become eligible for `zen/<model>` merely because a later resume command could consume a model. Conversely, once a row is genuinely model-aware, allowing `{model}` in `resume_args` is useful only if Finding 1 is fixed and the stored original model is substituted there.

  `standing_file` should not inherit `{model}` merely because argv fields do. v2's one-pass contract is explicitly a contract for “each declared argument.” The supplied evidence does not define `standing_file`'s full semantics, so I cannot confirm a concrete path-traversal break, but a caller-controlled model is already allowed to contain `/`; if `standing_file` is a path-valued field, model substitution there introduces filesystem/path semantics that the argv argument contract does not cover.
- **Suggested guard:** Define model-awareness narrowly and mechanically: **the base `args` template must contain at least one exact `{model}` token segment.** That is the unconditional launch vector and therefore the only safe capability declaration for this slice. Permit `{model}` in `workspace_args`, `standing_args`, and `resume_args` only when base `args` already makes the row model-aware; those fragments consume the same route/record model but never create model-awareness themselves. Do not permit `{model}` in `standing_file` in this slice; add it later only with an explicit path/data contract if there is a real use case. The provider/CLI load-time collision check should use this exact capability predicate, not “token occurs anywhere.”

### 3. The template grammar cannot represent a literal `{model}` and does not define repeated or unknown tokens
- **Severity:** Medium
- **Type:** edge case
- **Trigger / Repro:** Start from a pre-v2 CLI row that intentionally passes the literal bytes `{model}` to its worker:
  ```toml
  [cli.generator]
  executable = "/path/to/generator"
  args = ["--downstream-template", "{model}", "{task}"]
  ```
  Upgrade to v2 without changing the configuration. Also test `args = ["x{model}y{model}z"]` and `args = ["{mdoel}"]`.
- **Why it breaks:** Before this feature, `{model}` is just data. After this feature, the same bytes become cowork template syntax. The row can become model-aware, a bare exact dispatch can begin refusing, a same-name provider can make configuration loading fail, and the worker can no longer receive the literal string it previously received. v2 specifies one-pass rendering and opacity of inserted values, but it does not specify an escape for a literal known token. That is a real backward-compatibility and expressiveness break.

  The same missing grammar leaves two smaller ambiguities. First, a token repeated twice in one original argument should clearly produce two token segments and substitute the same value twice; “split once into literal and token segments” strongly suggests this but does not state “all occurrences.” An implementation that finds only the first occurrence leaves the second literal. Second, `{mdoel}` must have defined semantics. If every brace-shaped word is treated as an error, arbitrary argv data containing braces becomes a newly reserved language. If it is treated as literal, a typo fails closed for model routing because the row is not model-aware, but the contract should say so.
- **Suggested guard:** Specify the grammar, not only the rendering algorithm:
  1. every occurrence of an **exact known token** in the original template becomes a token segment, including repeated and adjacent occurrences;
  2. unknown brace sequences such as `{mdoel}` remain literal data unless the configuration format already has a reserved-placeholder grammar that says otherwise;
  3. provide an explicit way to encode a literal known token such as `{model}` without activating it, or add an explicit row-level opt-in/version that makes `{model}` syntax active only where requested.

  Do not casually choose an escape such as `{{model}}` or `\{model}` without checking existing argv behavior: either spelling may already be meaningful literal data. Add upgrade tests proving a legacy literal can still be expressed and that `x{model}y{model}z` renders both occurrences from the immutable original template.

### 4. Empty is not the only degenerate model: embedded NUL is not losslessly representable in process argv
- **Severity:** Medium
- **Type:** missing validation
- **Trigger / Repro:** Dispatch a model whose string is `abc\u0000def` to a model-aware CLI row, for example `zen/abc<NUL>def`. `ModelBackend`'s stated validation accepts it because both halves are non-empty. Render it into `args = ["-m", "{model}"]` and cross the final Swift/string-to-process argv boundary.
- **Why it breaks:** v2 deliberately accepts unusual but representable model bytes such as spaces, slashes, newlines, backslashes, `$1`, and a leading `-`. Embedded NUL is categorically different: POSIX process argv is carried as NUL-terminated C strings, so an argv element cannot represent an interior NUL byte losslessly. Depending on the process bridge, launch will fail before the worker sees anything, the bridge will reject conversion, or the value can be truncated to `abc`. Truncation is the dangerous case because cowork accepted one model string while the worker receives another. The supplied evidence does not include the process-spawn bridge, so the exact current behavior is unconfirmed, but the representability gap is real at the interface.
- **Suggested guard:** Before spawning a CLI backend, reject any rendered argv element that cannot be represented losslessly by the process API, with embedded U+0000/NUL as an explicit refusal. This is not “model validation” or a model catalog; it is transport validation, analogous to preserving the argv array. Keep whitespace-only, slash-containing, newline-containing, leading-dash, and Unicode model names legal if the process bridge preserves them byte-for-byte. Add a test at the spawn seam proving NUL never reaches launch as a truncated value.

## Survived
- **The load-time provider/model-CLI collision refusal survives.** Under the selector grammar v2 actually exposes, `[provider.zen]` and a genuinely model-aware `[cli.zen]` both claim `zen/x`, so the configuration is not “actually fine” merely because a human knows which one they intended. A transport-qualified selector could make such a configuration expressible, but v2 has no such syntax. Renaming one row loses no backend capability; it only changes the public selector name. Refusing at load is preferable to keeping a latent ambiguity until a particular dispatch occurs.
- A static `[cli.zen]` beside `[provider.zen]` is correctly allowed. The static CLI row does not claim `zen/x`, so there is only one model-qualified route. The only correction needed is Finding 2's exact definition of “model-aware.”
- The round-1 authorization decline is **defensible with a sharper trust statement**. CLI is in one sense more dangerous than the provider transport: a provider model is placed into a semantically fixed protocol field, whereas a CLI `{model}` is caller-controlled data inserted at an arbitrary row-author-chosen argv site and the worker may interpret an element as a flag, file, subcommand, or model depending on its parser. A fixed prefix such as `opencode/{model}` constrains bytes but does not, by itself, prove model semantics. However, because the trusted row author chooses the executable and the exact token site, that is an explicit delegation of authority. I do not see evidence in the supplied design that requires a cowork-level allow-list if the contract says this plainly. If config authors are *not* trusted to grant callers that argv-level authority, then the provider analogy is insufficient and the threat model needs revisiting.
- Replacing a repeated `{model}` token with the same opaque value at every occurrence is safe with respect to argv cardinality. It does not create argument injection; each declared argument still yields exactly one argument.
- Unknown token-like text can safely remain literal for this slice. In particular, `{mdoel}` does not make a row model-aware, so `zen/x` fails to select that CLI route rather than silently dropping `x`. The contract still needs to state this behavior so implementations do not diverge.

## Confidence & Gaps
The record finding is high-confidence at the design level: if the model is absent from all persisted dispatch state, later operations cannot derive it from the base row alone. I cannot say whether the current repository already persists the original backend selector, provider model, resolved invocation, or a backend-kind discriminator because those files were not supplied. The record type, serializer/migration code, `follow_up`/resume builder, and `list`/`status` rendering code would let me turn the migration and replay branches into confirmed implementation findings.

The `standing_file` filesystem risk is intentionally not claimed as confirmed because its exact type and use are not in the supplied evidence. I would need its configuration schema and the code that consumes it. Likewise, the embedded-NUL consequence at the current spawn seam needs the process-launch conversion code to distinguish “clean refusal” from “truncation” or “crash.”
