# Adversarial Findings

## Summary
**No build on v1.** The core `{model}` idea is viable, but the design has one High-severity namespace collision: a model-qualified dispatch can denote both a provider and a model-aware CLI row, and choosing either silently can route work to a backend the caller did not establish. The safest rule is: preserve legacy provider routing when the CLI row is not model-aware, but reject configuration (or at minimum the dispatch) when `[provider.X]` and a `{model}`-bearing `[cli.X]` coexist.

## Findings

### 1. A model-aware CLI row and provider row can claim the same dispatch
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Configure both:
  ```toml
  [provider.zen]
  # endpoint configuration

  [cli.zen]
  executable = "/opt/homebrew/bin/opencode"
  args = ["run", "-m", "opencode/{model}", "{task}"]
  ```
  Then dispatch `zen/big-pickle`.
- **Why it breaks:** The proposed order makes `[provider.zen]` win before the new CLI-model case (`2026-08-09-model-in-the-dispatch.md:109-124`). That has one legitimate reason: it preserves the existing meaning of `zen/x` in a configuration where `[provider.zen]` already exists. But once `[cli.zen]` contains `{model}`, the same string is also a complete request for that CLI row. There is no bit in `zen/big-pickle` that establishes which backend kind the caller intended. Provider-first therefore makes the model-aware CLI route unreachable; CLI-first is worse because it silently changes an already-valid provider dispatch. It also creates a configuration-mutation hazard: a working CLI dispatch `zen/big-pickle` can silently change destination if a `[provider.zen]` row is later added. That violates the stated rule that cowork must not claim more than it has established (`TARGET.md:19-22`). This is a **confirmed design ambiguity**, not an implementation hypothesis.
- **Suggested guard:** Treat the model-qualified namespace as a configuration invariant. If `[provider.X]` exists and `[cli.X]` declares `{model}`, reject the configuration with an explicit collision error. If changing config validation is too large for this slice, refuse `X/model` as ambiguous whenever both candidates exist. Do **not** pick one by precedence. Preserve the existing provider-first behavior only when `[cli.X]` is not model-aware, because in that case there is only one candidate capable of consuming a dispatch-time model. Add a regression test for adding a provider row after a model-aware CLI row; the same dispatch must never silently change destination.

### 2. “Do not validate model names” is also an undeclared authorization decision
- **Severity:** Medium
- **Type:** security
- **Trigger / Repro:** Configure a CLI whose model argument is unconstrained:
  ```toml
  [cli.runner]
  executable = "/path/to/harness"
  args = ["run", "-m", "{model}", "{task}"]
  ```
  Assume the harness can reach more than one model/provider using credentials already available to it. A caller that was previously only able to invoke a row with a fixed model can now dispatch `runner/<any model string accepted by the harness>`.
- **Why it breaks:** The design explicitly declines model validation because catalogs go stale and a bad identifier can be allowed to fail in the worker (`2026-08-09-model-in-the-dispatch.md:64-67`). That is sound for **existence validation**, but it is not the same question as **authorization**. Moving the model from fixed config into caller input changes the row from “the config author selected this model” to “the caller may select whatever this argument grammar reaches.” A worker can successfully accept a model that the config author never intended; there may be no worker failure for cowork to report. Depending on the harness, model choice can affect credentials used, network egress, billing, data handling, or capability. Those consequences are not established by the supplied evidence, so the security impact is conditional; the authority widening itself is confirmed. The example `opencode/{model}` is better than bare `{model}` because the fixed prefix constrains the rendered value, but the design does not state that such confinement is required (`2026-08-09-model-in-the-dispatch.md:38-43`).
- **Suggested guard:** Decide and document the trust boundary explicitly. If every MCP caller authorized to dispatch a row is also authorized to select any model string that row can reach, state that as part of the feature contract and test it. If not, add a **declarative, agent-agnostic** constraint such as an allowed prefix/pattern/set on caller-supplied model text. That is not model discovery and does not require cowork to recognize an agent or maintain a model catalog. Do not treat “the worker will reject unknown models” as an authorization control.

### 3. Substring `{model}` needs a one-pass, opaque rendering contract
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** Use:
  ```toml
  args = [
    "run",
    "-m", "opencode/{model}",
    "--rules={standing_file}",
    "{task}"
  ]
  ```
  Dispatch a model whose literal bytes contain another placeholder, for example `x{standing_file}`. If implementation performs sequential string replacements over the already-rendered argument and replaces `{model}` before `{standing_file}`, the worker receives `opencode/x<standing-file-path>` rather than the caller's literal model. A model containing `{model}` can likewise recurse or repeatedly expand in a naïve “replace until no tokens remain” renderer.
- **Why it breaks:** The design requires substring substitution for `{model}` but does not specify whether inserted caller bytes are ever scanned again as template syntax. Existing `{standing_file}` is also substring-based (`TARGET.md:7-10`), so substitution order can become semantically observable. The repo invariant says argv remains an array, but that alone does not prevent *template-language injection inside one element*. The supplied files do not include the renderer implementation, so this is a **strong hypothesis / specification gap**, not a confirmed current-code break.
- **Suggested guard:** Parse each original config argument once into literal/token segments and render from that immutable template. Replacement values are opaque data: never re-tokenize, recursively expand, regex-interpret, or scan bytes inserted by another token. One input argv element must always produce exactly one output argv element. Add adversarial tests where `{model}` contains `{model}`, `{standing_file}`, `{task}`, `$1`, backslashes, newlines, spaces, and slashes. The expected worker argument must contain those bytes literally except for platform-impossible values such as embedded NUL, which should be explicitly rejected before spawn if the process bridge cannot represent them.

### 4. The two refusals are correct only if “model supplied” is carried by the resolved route
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** Use an exact CLI row whose **name itself contains a slash**:
  ```toml
  [cli."zen/big-pickle"]
  executable = "/path/to/worker"
  args = ["run", "-m", "{model}", "{task}"]
  ```
  Dispatch `zen/big-pickle`.
- **Why it breaks:** Existing resolution says exact CLI row name wins before `provider/model` parsing (`TARGET.md:12-17`), and the proposed design preserves “exact CLI row name wins outright” (`2026-08-09-model-in-the-dispatch.md:113-118`). Therefore this dispatch resolved by the exact-name path has **no dispatch-time model**, even though the raw string contains `/`. Refusal #1 must fire because the selected row declares `{model}` but the resolved request has no model. If implementation instead equates “contains a slash” with “model supplied,” it will inject `big-pickle` and silently reinterpret an exact row name. The mirror problem exists for refusal #2: with `[provider.zen]` plus a non-model-aware `[cli.zen]`, `zen/x` is a valid provider dispatch and must not be rejected merely because a same-prefix CLI row lacks `{model}`. The design's two refusals (`2026-08-09-model-in-the-dispatch.md:93-105`) are therefore right in substance but underspecified in where they run.
- **Suggested guard:** Make resolution produce typed state, conceptually:
  ```text
  exactCLI(row, model: nil)
  provider(row, model: x)
  modelCLI(row, model: x)
  ```
  Then apply the two refusal invariants only to the **selected CLI route**: `rowUsesModel && model == nil` refuses; `!rowUsesModel && model != nil` refuses. Never infer `model != nil` from slash presence after the fact. Add tests for an exact slash-named CLI row, provider + static CLI same base, and model-aware CLI + provider collision. This also prevents the new feature from accidentally changing the oldest exact-name resolution rule.

## Survived
- The first refusal is necessary. The spike already measured the failure mode: a bare dispatch to a row containing `{model}` launches today with the token literal, so refusing `rowUsesModel && resolvedModel == nil` is the correct hard guard (`2026-08-09-model-in-the-dispatch.md:83-87, 93-105`).
- The second refusal is also necessary **after a CLI-model route has been selected**. A qualified dispatch resolved to a CLI row with no `{model}` would otherwise discard caller intent and may run that row's baked-in/default model. Refusal is safer than warning (`2026-08-09-model-in-the-dispatch.md:98-105`).
- `{model}` should be **substring-capable**, not restricted to whole-element. With the stated invariant that argv is always an array and no command string is parsed, replacing a substring inside one existing element cannot add a second argv element. Spaces and slashes have already been measured to survive as one argument (`2026-08-09-model-in-the-dispatch.md:72-78`). The safety cost versus whole-element substitution is therefore **not argv injection**; it is only the downstream grammar of that one argument plus the rendering-order issue in Finding 3.
- The specific spelling `opencode/{model}` already gives the desired prefix and one-argv-element property. A whole-element-only token cannot express the same single argument without moving concatenation into some other declarative field or wrapper, which merely relocates the same string composition. Keep substring composition, but make rendering literal, one-pass, and non-recursive.
- Splitting on the first slash is consistent with the evidence: it preserves model identifiers that themselves contain slashes, and both halves being non-empty closes the obvious `zen/` and `/model` boundary cases (`TARGET.md:17`; `2026-08-09-model-in-the-dispatch.md:76-78`).
- Keeping effort as a row property is coherent with the slice boundary. The evidence establishes it as a separate axis for the cited harness rather than part of model identity (`2026-08-09-model-in-the-dispatch.md:46-49, 80-81`).

## Confidence & Gaps
The design-level namespace break is high confidence because it follows directly from the supplied resolution rules. The renderer and process-spawn implementation were not supplied, so I cannot confirm whether current substitution is one-pass/opaque, how embedded NUL is handled, whether regex replacement is used, or whether rendered strings can ever be re-scanned. To confirm those attacks, I would need the placeholder-rendering code and its tests plus the argv-to-process-spawn bridge.

The supplied evidence also does not establish the MCP caller trust model, model-dependent billing/egress behavior, or whether dispatch records persist the selected model for later supervision/resume. Those are required to grade Finding 2 above Medium or to attack resume/replay correctness. I would also want the config-validation code and resolver tests to verify that collision rejection happens before launch and that adding/removing a provider row cannot silently retarget an existing model-qualified CLI dispatch.
