# Adversarial Findings

## Summary
No-build as specified. The single first change is to replace the hand-written escape pass plus `Character`-boundary cutting with one canonical, byte-budgeted **Unicode-scalar token renderer**: property-defined unsafe scalars and literal backslashes become indivisible escape tokens, ordinary scalars remain UTF-8, and only complete tokens are appended while they fit.

## Findings

### 1. U+2028 and U+2029 still forge visual rows
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Put `safe\u{2028}d_VICTIM cancelled` or `safe\u{2029}d_VICTIM cancelled` in a task, workspace, backend, or damage detail, then render the row in a Unicode-aware terminal, log viewer, or model-facing UI that honours Unicode line and paragraph separators.
- **Why it breaks:** Confirmed break. The repertoire covers C0, DEL, C1, selected zero-width characters, and selected bidi controls, but U+2028 LINE SEPARATOR and U+2029 PARAGRAPH SEPARATOR are neither C0/C1 nor `Cf`; Unicode classifies them as `Zl` and `Zp`. Unicode's pattern-whitespace rules treat both as end-of-line characters. They therefore pass through untouched under the proposed rule while the design still claims that one row remains one row. Escaping LF and CR does not close a second line-breaking alphabet.
- **Suggested guard:** Escape every scalar whose general category is `Cc`, `Cf`, `Zl`, or `Zp`, rather than enumerating only familiar controls. Add real-wire fixtures for U+2028 and U+2029 in every string field and assert that the decoded field contains visible ASCII escape text and no line/paragraph separator scalar.

### 2. The hostile repertoire is a property set, not the proposed list
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Insert any omitted invisible or directional scalar, for example U+200F RIGHT-TO-LEFT MARK, U+061C ARABIC LETTER MARK, U+2063 INVISIBLE SEPARATOR, U+206A INHIBIT SYMMETRIC SWAPPING, U+FE0F VARIATION SELECTOR-16, or an E0000-plane tag character, beside an identifier or status word.
- **Why it breaks:** Confirmed incompleteness. Unicode 17's `Default_Ignorable_Code_Point` data includes many values absent from the design: U+00AD, U+034F, U+061C, U+115F–U+1160, U+17B4–U+17B5, U+180B–U+180F, U+200E–U+200F, U+2061–U+206F, Hangul fillers, variation selectors, shorthand and musical format controls, tag characters, and reserved future-format ranges. Some are `Cf`, some are combining marks or letters, and some are currently unassigned, so neither the current list nor “escape all `Cf`” is complete. Variation selectors and default-ignorables may be invisible while changing adjacent rendering; bidi marks can change ordering without using an embedding or isolate. The hand-maintained repertoire will also miss future assignments in reserved default-ignorable ranges.
- **Suggested guard:** Define and pin a Unicode security profile: escape `Cc ∪ Cf ∪ Zl ∪ Zp ∪ Default_Ignorable_Code_Point ∪ Noncharacter_Code_Point`, plus the literal backslash required by finding 4. Generate or test the table against a named Unicode version rather than copying ranges into ad hoc conditionals. Swift `String` cannot contain surrogate code points as Unicode scalars, but noncharacters such as U+FDD0 are valid scalars and need an explicit decision; escaping them is the deterministic choice. Do not broaden this into escaping all combining marks or all non-ASCII text.

### 3. `Character`-boundary truncation is mechanically the wrong unit
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Two minimal probes break opposite sides of the rule:
  1. Render `A` followed by ESC as `A\u{1B}` and choose a byte budget ending after `A\u{1`. Every ASCII code point in the escape is a separate Swift `Character`, so the cut is on a `Character` boundary while splitting the escape token.
  2. Render `"A" + 10,000 × U+0301 COMBINING ACUTE ACCENT + "B"` with a 2,048-byte field budget. Swift treats the `A` plus all combining marks as one extended grapheme cluster. A local Swift 6.2.1 probe measured that first `Character` at 20,001 UTF-8 bytes.
- **Why it breaks:** Confirmed design contradiction. Cutting the already-escaped `String` at arbitrary `Character` boundaries can leave a malformed token such as `\u{1`, so the proposed visible-escape language is not closed under truncation. Conversely, one Swift `Character` has no useful byte maximum: Unicode grapheme rules allow an arbitrary continuation of combining marks. The implementation must then either return an empty preview for a non-empty task, emit the oversized first grapheme and violate the byte bound, or invent a second fallback. “Valid grapheme boundary” and “hard encoded-byte maximum with useful progress” cannot both be the primitive.
- **Suggested guard:** Stream **raw Unicode scalars** into atomic rendered tokens. For an unsafe scalar, the token is the complete canonical ASCII escape; for an ordinary scalar, the token is that scalar's complete UTF-8 encoding. Append a token only when the whole token fits. This may truncate between a base and later combining marks, but it remains valid Unicode, preserves the hard byte bound, never splits an escape, and makes progress. Apply this renderer before the bound for task, workspace, backend, and damage detail. Test every possible budget position through `\u{10FFFF}` and a single grapheme larger than the whole field budget.

### 4. A literal backslash makes the rendering non-injective
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Compare two raw tasks:
  - Task A contains one actual U+001B ESC scalar.
  - Task B contains the six literal ASCII characters `\u{1B}`.

  Under the proposed renderer both produce the same visible text: `\u{1B}`.
- **Why it breaks:** Confirmed truthfulness failure. The rendering can no longer establish whether the caller supplied a control character or typed the visible escape notation literally. That contradicts the claim that escaping shows the caller's words rather than rewriting them ambiguously. It also creates a downstream activation hazard: any consumer that interprets the visible notation as an escape converts harmless literal text into a real control. The ambiguity does not itself execute ANSI in cowork's row, but it makes the evidence non-injective and unsafe to decode.
- **Suggested guard:** Escape backslash canonically as part of the same grammar—preferably `\u{5C}` if the design wants one notation, or `\\` with an explicitly specified grammar. Use one canonical hexadecimal form for all scalar escapes. Prove round-trip injectivity with pairs containing actual controls, literal `\u{...}` strings, repeated backslashes, braces, and text cut immediately before each token.

### 5. Putting escaping in `DispatchRow.rendered` does not by itself make bypass impossible
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** Add a future reader or diagnostic that logs `row.damageDetail`, serialises `row.workspace`, or interpolates `row.task.preview` directly instead of calling `row.rendered`.
- **Why it breaks:** Strong hypothesis; implementation evidence was not supplied. Centralising the function is better than asking every display boundary to remember, but the protection claim only holds if raw string fields cannot escape through another API. A public/raw `DispatchRow` plus an optional computed `rendered` view still permits exactly the forgotten-reader bug the design says it eliminates. Escaping backslashes also makes the renderer intentionally non-idempotent, so “apply it defensively everywhere” is not a safe fallback.
- **Suggested guard:** Enforce the boundary in types and serialisation. Keep raw record data internal, construct a distinct `RenderedDispatchRow` or `RenderedField` type, and make the MCP encoder, terminal formatter, and logger accept only that type. Do not expose both raw and rendered values under equally convenient APIs. Acceptance should drive the real MCP wire, terminal rendering, and logging path with the same hostile fixtures.

### 6. Newline unification is safer, but the compatibility claim is unproven
- **Severity:** Low
- **Type:** other
- **Trigger / Repro:** A consumer stores, compares, searches, or parses the shipped preview for `alpha\nbeta` as `alpha beta`. After this slice the same record renders as `alpha\u{A}beta`.
- **Why it breaks:** Strong hypothesis, not a confirmed contract break. Replacing space-flattening with a visible escape is the safer and more truthful mechanism: it preserves the fact that a newline existed and removes overlapping sanitisation paths. But it is observably different from shipped behaviour. The supplied material does not include the generated schema, release contract, or consumer tests needed to establish whether exact rendered preview text was promised stable. If it was, this is a compatibility change even though it is the correct security change.
- **Suggested guard:** Keep the one escape mechanism; do not retain a special newline path. State explicitly that rendered previews are a versioned presentation rather than stable task text, update golden fixtures, and test old-versus-new behaviour. If exact rendering is part of the protocol artefact, version that presentation rule or make the change through the project's normal compatibility mechanism.

## Survived
- Applying the byte bound **after** expansion is correct. Bounding raw text and then escaping would recreate the oversized-single-row failure.
- `task-truncated: true` remains truthful without a second reason field if its contract is: “not every raw task scalar is represented in `preview`.” It is true whether omission was caused by raw length or by escape expansion. `task-bytes` should continue to report the raw task's encoded length. A “hostile” truncation reason would be misleading because backslashes and legitimate format controls can also expand.
- Moving LF, CR, and the rest of C0 through one renderer is safer than maintaining a separate newline flattener. The compatibility question is separate from the security mechanism.
- Ordinary assigned non-ASCII scalars do not need blanket escaping. Confusable letters and mixed-script spoofing are broader problems than this slice's control/format visibility contract.
- Stripping remains the wrong operation. Canonical visible escaping preserves evidence while preventing the original scalar from reaching the display.
- Swift `String`'s Unicode-scalar model excludes surrogate code points, so no surrogate escape branch is required after valid `String` construction. Input decoding still needs its existing malformed-encoding policy before this renderer.

## Confidence & Gaps
The supplied design and official Unicode/Swift rules are sufficient to confirm the U+2028/U+2029 bypass, the incomplete repertoire, escape-token splitting, unbounded grapheme-cluster size, and backslash collision. I did not inspect the shipped `DispatchRow` type, field-specific byte limits, generated MCP schema, wire encoder, terminal/log readers, or the first slice's compatibility contract. Those are required to confirm whether raw fields can bypass `rendered`, whether every non-task field is bounded after escaping, and whether the newline representation change requires protocol versioning.
