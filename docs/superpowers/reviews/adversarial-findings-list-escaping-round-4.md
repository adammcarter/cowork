# Adversarial Findings

## Summary
No-build as specified. `workspace-display` and `backend-display` are adequate structure for this text wire, and the trusted damage/cursor fields are exempt by construction; the remaining break is the deliberate `task` exception, because a transformed display value still ships under the same name as the operational `dispatch(task:)` input.

## Findings

### 1. `task` remains a working copy-back trap
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Dispatch the raw task `inspect C:\tmp and preserve \u{1B} literally`. The list renderer escapes the two source backslashes, so the row contains a different display string while `task-truncated: false` truthfully reports that every raw scalar was represented. A model or text consumer copies the line labelled `task:` into a retry, `follow_up(task:)`, audit comparison, or another dispatch. The new task contains additional backslashes and is not the caller's original text.
- **Why it breaks:** Confirmed semantic inconsistency. `task-bytes` and `task-truncated` establish length and omission; they do not establish that the visible string has been escaped or is non-operational. In fact, `task-truncated: false` makes exact reuse look especially reasonable. The tool description says all row strings are display values, but round 3 already established that prose is insufficient where a transformed string can be copied into an operational input. `task` is also the exact name of the `dispatch` parameter, so the same affordance exists here even though a task is prose rather than an identifier. The new `workspace-display` and `backend-display` keys solve this structurally while `task` remains the lone ambiguous string.
- **Suggested guard:** Rename the line to `task-display:` or, more precisely, `task-preview-display:` in this slice. Keep `task-bytes` and `task-truncated`; consider `task-raw-bytes` only if the current name is not already unambiguous in the generated reference. Exact task text remains behind `status`. Add an acceptance journey proving that no list line named exactly `task:` exists and that copying any `*-display` value is outside the operational contract.

### 2. `-display` is sufficient structure only if key matching is exact
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** A parser written for the shipped text surface matches keys by prefix, strips suffixes, or accepts both the former `workspace:` and the new `workspace-display:` as aliases. It then presents the rendered value through an old exact-workspace field or passes it to an operational call.
- **Why it breaks:** Strong hypothesis, not a defect in the spelling itself. On a `key: value` text wire, the key is the available structural discriminator, and `workspace-display:` is materially better than `workspace:`. It is weaker than a nested typed value only if consumers or cowork's own parser normalise the key back into the old meaning. The supplied design does not include the generated reference or parser behaviour needed to prove exact matching and removal of the old keys.
- **Suggested guard:** Treat the complete key spelling as protocol syntax: exact match only, old keys absent, no suffix stripping, no compatibility alias, duplicate keys refused or represented deterministically. Pin the generated reference and a consumer fixture that rejects `workspace:`, `backend:`, `workspace-display-extra:`, case variants, leading/trailing-space variants, and duplicate display lines.

### 3. Damage text is exempt only while its trusted provenance is enforced by type
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** A later damage case interpolates `Error.localizedDescription`, a decoder coding path, a filename, an offending source fragment, or another arbitrary string into `detail:` because existing damage details are treated as harmless renderer-owned text.
- **Why it breaks:** The current cases described by the user—fixed English plus bounded ASCII numbers and a fixed error code—are safe and do not need escaping or bidi framing. The risk is provenance drift: the line's exemption is based on where every interpolated value comes from, not on the field name `detail`. One future arbitrary string silently restores newline, bidi, inflation, and copy ambiguity through a path deliberately outside the untrusted renderer.
- **Suggested guard:** Represent the exempt detail as a closed trusted type whose cases render fixed ASCII text and canonical ASCII decimal integers only. Do not expose a `String` initializer or arbitrary interpolation. Any future string-bearing diagnostic must use `RenderedField` and its bound/frame. Add a compile-time/API test where possible, plus fixtures proving every current damage variant contains only the expected ASCII repertoire and remains under its encoded maximum.

### 4. Cursor output is safe only after canonical construction and validation
- **Severity:** Low
- **Type:** missing validation
- **Trigger / Repro:** Construct a cursor from an identifier before applying the `d_` plus UUID validator, or allow an alternate cursor encoder that emits padding, line wraps, standard Base64 `/` and `+`, or an unbounded textual diagnostic alongside failure.
- **Why it breaks:** Under the stated mechanism, the cursor line is safe: validated identifier data is encoded into a bounded Base64URL token whose alphabet contains no control, bidi, or line-breaking scalar. The directory name's original characters cannot reappear through Base64URL. The residual is implementation drift rather than a design flaw.
- **Suggested guard:** Pin the token alphabet to `[A-Za-z0-9_-]+`, forbid padding and line wrapping, validate identifiers before token construction, and assert a hard cursor length maximum. The cursor line needs neither untrusted escaping nor FSI/PDI. Test all alphabet characters, maximum token length, malformed directory names being excluded before cursor creation, and the final wire containing exactly one cursor line.

## Survived
- **`workspace-display:` and `backend-display:` are an adequate structural distinction for a text-line wire.** A nested object would give typed JSON clients a stronger shape, but this protocol has only key spelling. A consumer that deliberately ignores `-display` would also be capable of ignoring a nested member name; the protocol need not defend against arbitrary semantic erasure. Exact-key tests remain required.
- **Current `detail` and `error` lines are exempt by construction** if `error` is a closed ASCII code vocabulary and `detail` is fixed renderer-owned ASCII plus bounded canonical decimal facts. They require neither escaping nor bidi isolation because no untrusted scalar enters them.
- **The cursor line is exempt by construction** when the listed identifier is validated first and the final token is bounded, canonical Base64URL. The source directory name is not rendered directly.
- **Trusted FSI…PDI framing survives.** In a conforming UAX #9 implementation, each isolated untrusted field cannot reorder fixed row syntax or another field. Caller controls remain escaped; neutral and bracket processing stays within the isolating run. A reader that strips or ignores isolates receives only the explicitly narrowed round-2 guarantee.
- **FSI remains preferable to LRI.** It preserves natural direction for legitimate RTL fields. A leading visible escape can cause FSI to resolve LTR, but that affects internal readability rather than isolation.
- **The scalar renderer remains bounded and injective:** property-based unsafe selection, canonical uppercase escapes, backslash reservation, whole-token emission, no post-render cut, `budget >= 10`, and raw/rendered type separation close the earlier mechanical failures.
- **Final-wire byte accounting is the correct boundary.** The maximum-row proof must include frames, JSON encoding, doubled backslashes, fixed keys, cursor, and every success and damage variant.

## Confidence & Gaps
The v4 design is sufficient to confirm the `task` naming inconsistency and to clear the stated current damage and cursor cases under their supplied provenance. I could not inspect the actual text grammar, generated tool reference, row parser, `RenderedField` APIs, damage enum, cursor encoder, or the complete final-wire maximum-row fixture. Those artefacts are required to confirm exact key matching, removal of old aliases, trusted-detail closure, canonical Base64URL, and that every row variant is represented in the encoded-ceiling test.
