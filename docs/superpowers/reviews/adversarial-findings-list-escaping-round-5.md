# Adversarial Findings

## Summary
BUILDABLE. The final grammar closes the previously confirmed breaks: every transformed caller value is structurally labelled as display-only, hostile scalars are rendered through a bounded injective token grammar, trusted bidi isolation contains ordinary RTL text in conforming renderers, and all exempt text is closed to validated renderer-owned alphabets.

## Findings
None

## Survived
The design should pass the red station only when all of the following are red first and then independently green:

1. **Exhaustive unsafe-scalar predicate.** For every valid Unicode scalar, independently compute whether it belongs to `Cc`, `Cf`, `Zl`, `Zp`, `Default_Ignorable_Code_Point`, `Noncharacter_Code_Point`, or is literal backslash. Assert that every such scalar takes the escape path and no scalar outside the profile does.

2. **Named property-family fixtures.** Keep explicit, diagnosable fixtures for at least: NUL, TAB, LF, CR, ESC, DEL, one C1 control, U+2028, U+2029, LRM, RLM, Arabic Letter Mark, a bidi embedding/override, every isolate control, an invisible mathematical operator, CGJ, soft hyphen, Hangul fillers, a variation selector, an emoji variation selector, a tag character, ZWJ, ZWNJ, WORD JOINER, BOM, and representative noncharacters including U+FDD0 and U+10FFFF.

3. **Ordinary-scalar preservation.** Clean assigned scalars outside the unsafe profile remain byte-identical inside the rendered field content. Cover ASCII, accented Latin, CJK, ordinary emoji without default-ignorables, em dash, Hebrew, and Arabic.

4. **Canonical escape grammar.** Unsafe scalars render exactly as `\u{HEX}` with uppercase hexadecimal and no leading zeroes. Backslash renders exactly as `\\`. No alternate spelling, lowercase form, padding, or redundant zero is accepted as canonical output.

5. **Injectivity and round trip.** The test decoder satisfies `decode(encode(source)) == source` over every valid scalar and adversarial multi-scalar strings. Explicitly distinguish a real ESC, literal source text `\u{1B}`, one source backslash before that text, two source backslashes, braces, repeated escape-looking substrings, and adjacent escaped scalars.

6. **Exactly-once rendering by type.** Raw record strings and rendered fields are different types. No renderer over arbitrary already-rendered strings is exposed. A rendered field cannot be passed to the renderer again, and no raw field can reach the MCP, terminal, or log row without constructing the rendered row type.

7. **Whole-token budget enforcement.** The walker iterates raw Unicode scalars and appends either the scalar’s complete UTF-8 token or one complete escape token only when the whole token fits. Assert that output bytes never exceed the supplied content budget and that no output ends with a partial `\`, `\\`, `\u`, `\u{`, hexadecimal prefix, or missing closing brace.

8. **Token-width boundary matrix.** Exercise budgets `0...11` against representative tokens of every attainable width: one-byte ASCII, two-byte backslash and UTF-8 scalars, three- and four-byte UTF-8 scalars, and escape tokens from five through ten bytes. Pin exact consumed-scalar count, rendered bytes, and truncation state at one byte below, exactly at, and one byte above each token size.

9. **Checked production budget floor.** Every row field that promises visible progress for non-empty input rejects configuration below ten content bytes. The generic walker remains total for zero and all smaller budgets and may return an empty truncated prefix there.

10. **No grapheme-based bound.** A base scalar followed by at least 10,000 combining marks remains bounded by scalar tokens, does not hang or allocate without limit, and may truncate between scalars while preserving valid UTF-8. No `Character`-boundary or post-render substring operation exists.

11. **No ZWJ carve-out.** An emoji ZWJ sequence such as `👩‍💻` visibly renders the ZWJ as `\u{200D}` in `list`; the exact original remains available behind `status`. Variation selectors and other default-ignorables receive the same treatment.

12. **Newline and row-forgery closure.** LF, CR, CRLF, NEL, U+2028, and U+2029 in every untrusted display field remain visible escape tokens and never add a physical or logical row. Include payloads containing complete fake keys and records after each separator.

13. **ANSI and terminal-control closure.** ESC sequences for colour, cursor motion, clear-screen, erase-line, OSC titles/links, BEL termination, and C1 control forms arrive only as visible ASCII escapes and cannot alter terminal state.

14. **Task truncation truthfulness.** `task-truncated` is true exactly when not every raw task scalar is represented in `task-display`, including the case where raw bytes fit but escape expansion does not. It is false only when every raw scalar was emitted. `task-bytes` always reports the true encoded length of the raw task, independent of rendered size.

15. **Workspace truncation truthfulness.** `workspace-truncated` obeys the same scalar-representation rule for `workspace-display`; a transformed but complete path is not marked truncated, while an omitted raw scalar is.

16. **Trusted bidi frame placement.** Every untrusted rendered field in every success-row shape is wrapped exactly once in renderer-owned FSI followed by matching PDI after escaping and content bounding. The trusted frames are outside the content budget but inside final-row accounting.

17. **Caller bidi controls cannot affect framing.** Caller-supplied LRI, RLI, FSI, PDI, embeddings, overrides, marks, and Arabic Letter Mark are visible escape tokens inside the trusted frame and cannot terminate, nest, or alter cowork’s active isolation.

18. **Ordinary RTL containment.** In a conforming UAX #9 reference renderer, plain Hebrew and Arabic containing no controls cannot reorder fixed row syntax, the real dispatch identifier, another field, or another row. Cover Latin IDs, European and Arabic digits, colons, quotes, brackets, parentheses, slashes, and leading/trailing neutrals.

19. **FSI internal-direction cases.** Pin rendering for: leading visible escape followed by RTL text; RTL text followed by an escape; fields containing only neutrals; mixed RTL/LTR runs; paired brackets; numbers; and empty fields. These may change internal readability but must not cross the isolate boundary.

20. **Unsupported-isolate caveat.** A test or documented fixture that removes only cowork’s trusted FSI/PDI demonstrates the deliberately weaker fallback: caller controls remain escaped and row count remains fixed, but no claim is made that ordinary RTL cannot reorder surrounding syntax in a non-conforming or control-stripping renderer.

21. **Structural display keys.** The final wire contains exactly `task-display:`, `workspace-display:`, and `backend-display:` for transformed caller values. The old `task:`, `workspace:`, and `backend:` keys are absent, are never aliases, and are not accepted by any parser or compatibility path.

22. **Exact key grammar.** Keys are matched exactly and case-sensitively. Reject or distinguish prefix/suffix variants, whitespace variants, `workspace-display-extra:`, duplicate display keys, and old/new key pairs in the same row. No consumer fixture may normalise `-display` away.

23. **Operational-value separation.** The tool description and generated reference state that `*-display` values are presentation only and that exact task, path, and backend values are obtained through `status`. An integration fixture with literal backslashes proves that list display text differs from the exact operational value and is never silently reused by cowork.

24. **Closed trusted damage detail.** Damage-detail construction is a closed type with only fixed ASCII fragments and canonical bounded decimal integers. It exposes no arbitrary `String`, interpolation, `localizedDescription`, coding path, filename, source fragment, or underlying error description.

25. **Damage-code closure.** `error:` is drawn from a closed, bounded ASCII code vocabulary. Every damage variant has a named fixture, fixed spelling, and maximum encoded size.

26. **Damage-row provenance regression.** A compile-time/API test or equivalent review gate proves that adding a future string-bearing damage fact cannot use the trusted-detail constructor; it must enter through the bounded rendered-field path with escaping and isolation.

27. **Identifier validation before rendering or cursor minting.** Only the canonical `d_` plus UUID identifier shape and length can become a listed `id` or enter a cursor. Malformed, oversized, control-bearing, Unicode, hidden, and lookalike directory names are rejected or represented through the existing bounded damage mechanism before either output path.

28. **Cursor alphabet and bound.** The emitted cursor is canonical unpadded Base64URL using only `[A-Za-z0-9_-]`, with no line wrapping and a hard maximum length. Exercise every alphabet character, the maximum valid token, invalid padding, standard-Base64 `+`/`/`, embedded whitespace, and overlength input.

29. **Cursor exemption proof.** The final `cursor:` line contains no scalar requiring the untrusted renderer or bidi frame. Its source identifier is validated before token construction, and raw directory-name text can never appear directly in the line.

30. **Final MCP-encoded maximum row.** Compute the ceiling from bytes produced by the real MCP encoder—not intermediate `String.utf8` counts. Include fixed keys and punctuation, every maximum-sized display field, all trusted FSI/PDI frames, doubled backslashes, Unicode/JSON quoting behaviour, task/workspace fact lines, maximum fixed vocabularies, and the maximum cursor.

31. **Every row variant fits independently.** Run the final-wire ceiling assertion for every success lifecycle/state combination and every tagged damage/initialising variant. The page byte budget is at least the largest encoded row, so one valid row can never recreate the return/skip/stall/fault dead end.

32. **Page interaction at the ceiling.** Put a maximum-sized row first, in the middle, and last in a traversal. Prove that it is returned without exceeding the page budget, that the cursor advances monotonically, and that later rows remain reachable.

33. **All untrusted fields simultaneously hostile.** Build one real row whose task, workspace, and backend each contain maximum expansion, escape-looking literal backslashes, newline separators, ANSI, bidi controls, ordinary RTL text, combining floods, and default-ignorables. Assert per-field bounds, frames, key spelling, final-wire ceiling, and one-row preservation together.

34. **Real MCP-wire journeys.** Drive the real binary and MCP encoder. Verify decoded tool output—not merely a renderer unit—contains the canonical visible escapes, trusted frames, final display keys, correct raw-length/truncation facts, no old aliases, unchanged row count, and no raw hostile caller scalar.

35. **Terminal and log adapters.** Exercise each actual terminal and logging path from the rendered row type. Confirm exactly-once rendering, no raw-field bypass, no second escaping, and the explicitly scoped bidi guarantee for the renderer each path actually uses.

36. **Baseline compatibility.** The existing one-row forge journey, unchanged row-count journeys, pagination journeys, and the 14-placeholder baseline remain green. Replace the obsolete raw-prefix assertion with: `task-display` is the canonical token rendering of a raw-Unicode-scalar prefix, and `task-truncated` reports whether that prefix omitted any raw scalar.

37. **Unicode-table drift signal.** Pin the toolchain Unicode profile/version in test diagnostics. When a toolchain upgrade changes a scalar’s property membership, the exhaustive predicate test and at least one named fixture fail with the scalar and old/new classification visible; the grammar must not drift silently.

## Confidence & Gaps
The design is buildable, not proven implemented. The remaining caveats are boundaries rather than missing mechanisms: bidi containment is claimed only for isolate-conforming renderers; `*-display` values are never operational values; damage detail remains safe only while its closed trusted type admits no arbitrary strings; cursor exemption depends on validation and canonical Base64URL construction; and the page guarantee depends on the measured final MCP-encoded maximum row remaining below the configured page-byte budget. The red matrix above must exercise the real row constructors and wire paths, not only the scalar walker.
