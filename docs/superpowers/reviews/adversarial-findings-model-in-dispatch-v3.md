# Adversarial Findings

## Summary
**No build on v3.** Two blocking assumptions are false: refusing literal `{model}` does not fail loudly on every path — a legacy literal silently creates a new model-qualified launch namespace — and `route == absent` cannot mean legacy exact CLI because provider/model dispatches already existed before the route field. The profile decision is also internally at odds with the profile system's stated "no future members without review" invariant.

## Findings

### 1. A legacy literal `{model}` silently creates a new dispatch namespace
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Before this feature, configure a perfectly valid CLI row that intends `{model}` as literal downstream data:
  ```toml
  [cli.generator]
  executable = "/path/to/generator"
  args = ["--downstream-template", "{model}", "{task}"]
  ```
  With the old resolver:
  - `generator` → exact CLI row, launches and passes literal `{model}`.
  - `generator/anything` → no exact CLI row, no `[provider.generator]`, therefore **refused**.

  Upgrade the same configuration to v3, with no provider collision. Now dispatch:
  ```text
  generator/anything
  ```
  The row is classified model-aware solely because its base `args` contains `{model}`. Resolution therefore returns `modelCLI(generator, model: "anything")`, and the worker launches with:
  ```text
  --downstream-template anything
  ```
- **Why it breaks:** The escape decline argues that the compatibility hazard fails loudly: the bare `generator` route now refuses, and a provider collision refuses at load. That covers only two paths. The newly-added **qualified** path does the opposite: an input that previously had no backend silently becomes valid and launches a worker with changed argv. This is not merely loss of an obscure literal spelling; the existing row has acquired an entire `generator/<caller-controlled>` namespace without the config author opting into model routing. If a project profile already permits `.cli("generator")`, Finding 3 compounds this by making the new namespace immediately reachable through the existing profile.

  This is a confirmed design break from the stated old and new resolution rules, not an implementation hypothesis. It satisfies the requested standard: the same pre-existing configuration can now produce an unexpected successful launch rather than a refusal.
- **Suggested guard:** The no-escape decline does not survive. The cleanest guard is either:
  1. add a way to express a literal known token so existing meaning remains expressible; or
  2. make model routing require an explicit row-level opt-in/version marker, so the bytes `{model}` alone do not activate a new selector namespace.

  An explicit activation bit is actually stronger migration protection than an escape because it distinguishes "this existing text is literal" from "this row intentionally joins the new routing grammar." If you keep token-presence as the capability declaration, then an escape (or config-version migration that rewrites legacy literals) is required. Add an upgrade test proving a pre-v3 literal `{model}` row does **not** make `row/x` launch unless the author explicitly opts in.

### 2. `route == absent` already misclassifies legacy provider records
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Before v3, dispatch an endpoint backend such as:
  ```text
  nvidia/meta/llama-3.1-8b-instruct
  ```
  Persist its record under the old schema, which by definition has no new `route` field. Upgrade to v3 and decode that record.
- **Why it breaks:** v3 states that endpoint backends **already** used `provider/model` routing before this slice. Therefore a record with no new route field can absolutely be a historical provider route. The proposed absent-case says the opposite: "an absent route means the record predates model routing, so it is an exact-name CLI route carrying no model." The first half is true only for the new **CLI** model-routing feature; model routing as a record fact did not begin with this slice.

  Consequences:
  - If follow-up trusts the decoded `exactCLI` route, a previously followable provider record can become un-followable because there is no CLI row named `nvidia/meta/llama-3.1-8b-instruct`.
  - Worse, if such an exact CLI row exists now or is later added, the historical provider conversation can be continued through that CLI row. That is the same silent-retarget class v3 correctly refuses elsewhere.

  The backend string cannot repair this generally. Exact CLI row names containing `/` were already legal, and historical resolution gave exact CLI precedence over provider parsing. For a legacy slash-bearing record, the string alone cannot prove whether the original launch was exact CLI or provider after configuration has changed.

  The mixed-version concern makes the inference even weaker. If an older binary can read a newer record, mutate it, and re-encode a generation without preserving unknown `route`/`model` fields, a record can lose those fields **after** model routing shipped. The supplied evidence does not include the old encoder/unknown-field behavior, so field stripping is a strong hypothesis, not a confirmed implementation break; the legacy-provider counterexample above is already confirmed without it.
- **Suggested guard:** Do not decode absence as `exactCLI`. Decode it as an explicit legacy state whose historical route is not yet established, for example:
  ```text
  legacyRouteUnknown(selector)
  ```
  Then recover only what the historical grammar can prove:
  - legacy selector with **no slash** → historical provider routing was impossible, so exact CLI is established;
  - legacy selector with a slash → exact CLI vs provider is historically ambiguous from the string alone. Use another persisted fact if one exists; otherwise `follow_up` must refuse rather than reconstruct from today's config.

  For mixed-version safety, "field absent" must never double as a writer-age/version proof. If old binaries can rewrite newer records, persist immutable record-schema/provenance information that old writers cannot silently erase, or reject writes from a binary that does not understand the record generation it is mutating. Tests need at least: legacy provider record, legacy slash-named exact CLI record, and new model-CLI record passed through any supported downgrade/re-upgrade path.

### 3. `.cli("zen")` is now the wildcard the profile design says it does not have
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** At time T1:
  1. A project profile permits `.cli("zen")`.
  2. `[cli.zen]` is model-aware.
  3. The underlying harness can reach model `A`, so `zen/A` is usable.

  At time T2, make **no project-profile change and no cowork profile change**. The harness/provider behind the CLI gains model `B`. Dispatch:
  ```text
  zen/B
  ```
  v3 says the existing `.cli("zen")` profile permission authorizes it automatically.
- **Why it breaks:** The profile system's stated reason for having no wildcard or pattern is that a backend added later must not join a profile that nobody revisited. v3 then deliberately gives `.cli("zen")` exactly that dynamic-membership property across the model dimension: every future model the row can reach joins the profile automatically.

  Calling it a row rather than a model does not remove the policy effect. The same design already treats one endpoint model as a distinct profile identity (`.model(provider:, model:)`), so the transport now changes the granularity of authorization: an endpoint profile can approve A and deny B; the CLI equivalent can only approve the whole evolving set. The asymmetry is not harmful merely because it is hidden; stating it makes the tradeoff visible but does not restore the invariant.

  There is a concrete migration regression too. Seven static CLI rows could previously be exposed to projects independently. Collapsing them to one model-aware row removes that expressiveness. The user can recover it only by keeping/adding per-model static rows — giving back the configuration duplication this slice is meant to remove.
- **Suggested guard:** Make future-model authority explicit instead of overloading `.cli`:
  ```text
  .cli("zen")                    // existing whole-row/static semantics
  .cliModel("zen", "A")          // one CLI model
  .cliModels("zen")              // explicit all-current-and-future-models grant
  ```
  Exact spelling is not important; the invariant is. A profile author who wants the convenience of every future model should have to choose the wildcard semantics explicitly. If the product decision is instead that `.cli("zen")` intentionally means "all behavior this mutable row can ever acquire," then the old no-future-members statement is no longer an invariant and must be narrowed accordingly. You cannot simultaneously claim both semantics.

### 4. `list`/`status` now surface hostile caller text without an output-encoding contract
- **Severity:** Medium
- **Type:** security
- **Trigger / Repro:** Dispatch a legal model containing control/display structure, for example:
  ```text
  zen/good-model
  state: succeeded
  ```
  or a model containing terminal control characters such as ESC sequences, then inspect `list` or `status`.
- **Why it breaks:** v3 deliberately allows a model to contain a newline and places no model-text constraint beyond already-shipped transport validation. It also newly requires `list` and `status` to surface the stored model. That moves caller-controlled arbitrary text from the launch path into a human/machine reporting surface.

  If those surfaces interpolate the model raw into a line-oriented record, terminal output, table, or other non-structured rendering, a caller can forge apparent rows/fields or emit terminal control sequences. If they return structured data with correct escaping, the attack fails. The supplied evidence does not include `list`/`status` rendering, so this is a **strong design-gap hypothesis**, not a confirmed implementation break.
- **Suggested guard:** State the rendering contract now: model is untrusted display data. Structured outputs must encode it as a string; textual/terminal surfaces must use the same hostile-scalar escaping policy as other caller-controlled fields, with newline and C0/C1/ESC controls covered explicitly. Add a test using a model containing newline, tab, quotes/backslashes, and ESC and prove one logical model value cannot create a second logical output field/row or terminal command.

## Survived
- **Persisting route + model is the right fix.** Once historical route identity is known, follow-up must use that persisted route and model rather than re-splitting today's selector or accepting today's default. The problem is only the proposed migration meaning for records that predate those fields.
- **Base `args` as the sole model-awareness surface survives.** `workspace_args`, `standing_args`, and `resume_args` are conditional fragments; allowing them to create the capability would make routing depend on request shape. Keeping them as secondary consumers of an already-established model is coherent.
- **Repeated known tokens and literal unknown tokens survive.** Replacing every known-token occurrence from the immutable source template is deterministic, and leaving `{mdoel}` literal is safer than guessing.
- **The NUL handling survives on the supplied evidence.** v3 points to an existing dispatch-name refusal before route classification and adds a regression test, which is exactly the right layer because both provider and model-CLI model strings are carved out of that name.
- **The load-time provider/model-aware-CLI collision refusal still survives.** None of this creates a reason to choose precedence between two live claimants of the same selector.
- The follow-up implementation should share **route materialization and validation**, not blindly re-run name-to-route resolution. A persisted `exactCLI` route must stay exact even if deleting that row would cause the same string to resolve as `modelCLI` today; v3's acceptance criteria already point in that direction.

## Confidence & Gaps
Findings 1 and 2 are high-confidence design breaks derived directly from the supplied old/new resolver semantics. Finding 3 is also a direct policy contradiction if the profile rule quoted in v3 is intended as an authorization invariant rather than merely an observation about the current enum.

The mixed-version field-stripping branch of Finding 2 cannot be confirmed without the record encoder for the old and new binaries, the generation-write path, and the compatibility behavior for unknown fields/schema versions. Those files would determine whether a downgrade refuses a new record, preserves unknown fields, or silently strips route/model on the next generation.

Finding 4 needs the actual `list` and `status` serializers/renderers to graduate from design gap to confirmed exploit. After the two blocking migration fixes, **profile semantics is the weakest remaining architectural seam**: v3 must choose between stable profile membership and automatic authority over future CLI models rather than describing both as true.
