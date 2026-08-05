# Adversarial Findings

## Summary
No-build as specified. The single first change is to define a **canonical, bounded, three-valued filter evaluator**: a damaged or initialising record may be `match`, `noMatch`, or `unknown`, and the tool must preserve that uncertainty rather than silently discarding it.

## Findings

### 1. Damaged records make filter membership unknowable
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** The records root contains an unreadable, undecodable, oversized, or still-initialising dispatch `d_X`. Call `list(task: "auth")`, `list(state: running)`, or any filter whose required field cannot be established from `d_X`.
- **Why it breaks:** Confirmed contract hole. The shipped `list` deliberately reports damaged and initialising candidates instead of silently losing them. Filtering introduces a binary decision the design does not define. Dropping `d_X` states, without evidence, that it does not match; returning it as an ordinary result states that it does match. Either violates cowork's governing rule that it must never state what it has not established. The problem is sharper for recovery: the damaged row may be the dispatch whose lost response the caller is hunting.
- **Suggested guard:** Define filter evaluation with three-valued AND semantics:
  - any definitively false predicate → exclude;
  - every predicate definitively true → include as a match;
  - no false predicate and at least one unevaluable predicate → include the tagged damaged/initialising row with `filter-membership: unknown` and, preferably, the unknown fields.

  Unknown rows consume row and byte budgets. Every candidate still consumes the examination budget. Add fixtures where an exact `id` predicate can definitively exclude a damaged row, where every requested field is unknown, and where one predicate is true while another is unknown.

### 2. A candidate-count budget does not bound filtering work
- **Severity:** High
- **Type:** resource exhaustion
- **Trigger / Repro:** Submit a task filter containing tens of megabytes of Unicode text, or examine the allowed number of records where each raw task is near the record reader's maximum and requires normalization, full case folding, and substring search.
- **Why it breaks:** Confirmed for the filter input and unproven for candidate records. The examination counter starts only after the request's filter has been decoded and transformed, so an unbounded needle can exhaust memory and CPU before one candidate is charged. Candidate count also bounds cost only if a hard pre-decode record-size limit already exists and the case-fold/search implementation has a proven per-byte bound. The design supplies neither limit. Full folding and normalization may expand text, so bounding only the raw filter repeats the escaping slice's earlier mistake of bounding before transformation.
- **Suggested guard:** Bound the complete work unit:
  1. reject filter strings above a raw UTF-8 byte limit before normalization;
  2. normalize/fold the task needle once and reject it if the transformed form exceeds its own byte limit;
  3. retain a hard pre-decode record-size limit;
  4. charge every visited candidate, including decode failures and definite nonmatches;
  5. either add an examined-raw-byte budget or prove `maxCandidates × maxRecordBytes × maximum transform expansion` is an acceptable request bound.

  Test one huge needle, maximum-fold expansion, maximum-sized tasks, and a no-match page where every candidate reaches the maximum permitted cost.

### 3. A cursor resumed under another filter silently skips valid matches
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Call `list(state: running)` and receive an empty page with a cursor after `d_M`. Resume that cursor using `state: failed`. Any failed record from `d_A` through `d_M` is now permanently absent from the second query.
- **Why it breaks:** Confirmed. A cursor that names only a lexical position is valid mechanically, but a caller changing the predicate usually intends a new traversal. Permitting the change converts an easy client mistake into a complete-looking false negative. Empty filtered pages make this especially likely because clients will routinely carry the cursor while adjusting the search.
- **Suggested guard:** Bind the cursor to a canonical semantic filter fingerprint and matching-profile version. Include every field, operator, explicit `null`, and absence; canonicalise field order and task-folding semantics before fingerprinting. Refuse a mismatch by name, such as `cursorFilterMismatch`, rather than restarting or accepting changed meaning. Do not embed the raw task query in the token. Test reordered equivalent filters, case-fold-equivalent task filters, one changed field, added/removed fields, null versus absent, and an upgrade of the matching-profile version.

### 4. “Filter by any column” is not an implementable operator contract
- **Severity:** High
- **Type:** missing validation
- **Trigger / Repro:** Call any of:
  - `list(id: "d_A1")`;
  - `list(workspace: "/repos/app")` when the persisted path is `/repos/./app`;
  - `list(workspace: null)`;
  - `list(task: "")`;
  - `list(backend: "Claude")` when the record says `claude`.
- **Why it breaks:** Confirmed design gap. Only task's operator is specified. The implementation has no accepted answer for exact versus contains, case sensitivity, path normalisation, null workspace, empty values, or partial IDs. Different reasonable implementations return different sets, and the cursor fingerprint cannot be canonical until these semantics exist.
- **Suggested guard:** Freeze a typed predicate table before implementation. The smallest credible contract is:
  - `id`: exact, case-sensitive, fully validated dispatch ID;
  - `state`: exact closed enum;
  - `backend`: exact, case-sensitive, bounded identifier;
  - `task`: locale-independent canonical caseless contains;
  - `workspace`: explicit exact comparison against the persisted raw value, with `null` represented distinctly from an absent filter.

  Reject empty no-op contains filters rather than silently turning them into an unfiltered traversal. If the owner wants workspace contains or path canonicalisation, that is a separate explicit operator, not an implementation guess.

### 5. State and backend cannot share the same “invalid value” rule
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Call `list(state: "runing")`, then call `list(backend: "retired-agent")` where that backend is absent from the current configuration but appears in an ended record created by an older or foreign cowork process sharing the root.
- **Why it breaks:** Confirmed from the whole-root scope. `state` is a closed lifecycle vocabulary, so `"runing"` is malformed and an empty result would conceal the typo. Backend membership is historical record data, not current capability data. A backend absent from today's config may still be present in old records; rejecting it against the current snapshot would hide a valid result. The two cases are not analogous.
- **Suggested guard:** Parse `state` through the schema enum and refuse unknown values before any scan. Validate backend only for accepted syntax and byte length; do not require current configuration membership. A syntactically valid backend with no matching record returns the owner's honest empty result. Likewise, reject malformed IDs but return empty for a valid nonexistent ID.

### 6. “Case-insensitive contains” needs a deterministic Unicode definition
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** Search:
  - `STRASSE` against `Straße`;
  - Greek `σ` against final sigma `ς`;
  - decomposed `A + ◌̊` against precomposed `Å`;
  - Turkish `I`, `İ`, `ı`, and `i` under machines with different locales.
- **Why it breaks:** Confirmed under-specification. ASCII lowercasing misses ordinary Unicode case relationships. Lowercasing is not full case folding. Case folding can expand one scalar into several, and folding alone does not preserve normalization. The design also states that full folding is locale-sensitive; Unicode Default Case Folding is language-independent and context-insensitive, except for an optional alternate Turkic profile. Selecting the process locale would make the same persisted records match differently on different machines.
- **Suggested guard:** Specify **Unicode canonical caseless contains** using the default, full, locale-independent profile: normalize and fold both raw task and query according to the Unicode canonical caseless matching model (`NFD(toCasefold(NFD(X)))`), then perform deterministic substring search on the transformed sequences. Pin the Unicode/matching-profile version and bind it into the cursor version or filter fingerprint. Do not use `NFKC_Casefold` for this natural-text search unless the owner explicitly wants compatibility characters and default-ignorables collapsed; that would be broader than searching the raw words. Red fixtures must cover sharp S expansion, all sigma forms, composed/decomposed equivalents, Cherokee, Turkic I behavior, and a query whose match exists only after multi-scalar folding.

### 7. Empty page plus cursor is valid only with a strict progress invariant
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** A page examines 500 nonmatching candidates and returns `rows: []` with `nextCursor`. Compare that with a bug that returns an empty page whose cursor still names the input position.
- **Why it breaks:** The two responses are semantically different, but cursor presence alone does not prove the implementation advanced. The earlier stall was dangerous because repeated calls could return no row and never cross the blocking candidate. Reintroducing the shape is defensible only if progress is part of the response contract and acceptance evidence.
- **Suggested guard:** Define:
  - the examination budget is at least one;
  - every cursor returned after an empty page is strictly after at least one candidate;
  - every candidate crossed—matched, rejected, damaged, or undecodable—counts;
  - `nextCursor` is absent only when the traversal is exhausted;
  - a candidate that must be returned but does not fit the remaining row/byte budget is not crossed.

  Expose `examined: N` or `advanced: N` so progress is directly visible; require `N > 0` whenever `rows` is empty and a cursor is present. Pin that the output cursor differs from the input and that repeated continuation eventually reaches a cursorless empty page on a finite unchanged root.

### 8. A raw-task match may be invisible in the returned preview
- **Severity:** Medium
- **Type:** edge case
- **Trigger / Repro:** Store a long task whose matching word occurs only beyond the bounded `task-display` preview, or search `STRASSE` against a preview containing `Straße`. The row matches, but its displayed preview does not visibly contain the literal query.
- **Why it breaks:** This is not a false match under the proposed contract, but it is a predictable caller trap. A model may treat the row as evidence of buggy filtering because the proof of the match is omitted or transformed. The design correctly chooses raw task matching, but it does not state that matching text may be outside the preview or visible only through case-fold equivalence.
- **Suggested guard:** State this consequence in the tool description and tests. Do not manufacture a second unbounded snippet. If stronger explainability is needed later, add a separately bounded, escaped `task-match-display` with explicit raw offsets or “match outside preview” provenance. For this slice, require callers to use `status` for exact text.

### 9. The proposed budget may still leave directory enumeration and sorting unbounded
- **Severity:** Medium
- **Type:** resource exhaustion
- **Trigger / Repro:** Populate the root with millions of syntactically valid dispatch directories and request a filtered page with a small examination budget.
- **Why it breaks:** Strong hypothesis, not confirmed by the supplied excerpt. The spike inspected only the row/byte checks inside `Listing.page(after:maxRows:)`. If the implementation first materialises and lexically sorts every identifier, it still performs O(root size) directory enumeration, allocation, and sorting before the examination counter can stop decoding. The third budget would bound records examined but not the scan's front half.
- **Suggested guard:** Inspect and test the code that supplies candidates to lines 463–484. If it materialises the whole root per call, either name that as an accepted independent bound with a maximum root size, build a resumable/indexed traversal, or charge enumeration work under a broader request budget. A test with a huge directory set and zero decoded records must prove whether the examination budget actually bounds wall-clock and memory.

## Survived
- **Server-side filtering belongs in `list`.** It reduces MCP transfer, repeated pages of irrelevant rows, and model attention. Caller-side filtering cannot recover those costs. It should not be sold as reducing filesystem work unless an index is added.
- **Matching task text against the raw task is correct.** Searching the escaped `task-display` would make query semantics depend on presentation hardening and would force callers to know escape notation.
- **AND is the correct composition rule** once each field's predicate and three-valued behavior are explicit.
- **An exhausted no-match query should return zero rows and no cursor.** An intermediate empty page with a cursor means only “no matches in this examined slice; traversal remains,” not “the whole query has no matches.”
- **Filtering by ID is coherent as an exact predicate.** It is redundant with `status(id)` for a single lookup but useful in a uniform filter object and when combined with state or other predicates. Partial-ID matching should not be inferred.
- **A third progress budget is necessary.** Row count and output bytes cannot charge discarded candidates. The surviving form is an examination/work budget with the guards in findings 1, 2, and 7.
- **Current-config absence is not backend invalidity.** Whole-root history makes that distinction necessary rather than optional.

## Confidence & Gaps
The supplied design confirms the uncharged-discard problem, the undefined per-field semantics, the cursor/filter mismatch, and the malformed-state versus historical-backend distinction. Unicode's current standard confirms that Default Case Folding is locale-independent, full folding may expand text, and canonical caseless matching requires normalization around folding. I could not inspect the shipped filter schema, record pre-decode size cap, `identifiers()` implementation, sorting/allocation path before lines 463–484, damage-row types, cursor payload, or Foundation/ICU API selected for matching. Those artefacts are required to confirm whether candidate count already implies a hard byte bound, whether root enumeration remains unbounded, and whether any implementation API silently introduces locale-dependent behavior.
