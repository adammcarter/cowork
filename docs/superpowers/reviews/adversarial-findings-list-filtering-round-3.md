# Adversarial Findings

## Summary
BUILDABLE with named caveats. The v3 design closes the correctness blockers; the examination budget truthfully bounds record decoding and filter evaluation, but it does not bound the pre-existing whole-root directory enumeration and lexical sort.

## Findings
None

## Survived
The design survives the round-three attack under these conclusions:

- **Whole-root enumeration is not a blocker for this slice.** Filtering does not create or enlarge the per-page identifier enumeration and sorting step; it exposes an existing cost. The contract must not say the request or the whole scan is bounded. It may say only that candidate decoding/evaluation is bounded after identifiers have been enumerated and sorted. A full filtered traversal can still repeat that front-half work once per page, so an index remains a separate performance deliverable rather than a hidden property of this slice.
- **Use an explicit matching-profile identifier, not a hash of the Unicode tables.** The identifier must name the algorithm and the Unicode data version, for example a project-owned `canonical-caseless-v1/unicode-X.Y` profile. A hand-maintained version is sufficient only when tests mechanically fail if the implementation’s Unicode data changes without the identifier changing. If matching relies on ambient OS/toolchain tables whose version cannot be pinned or queried, the profile is not actually stable enough for restart/build-spanning cursors.
- **ID decidability is worth pinning as an evaluator invariant, not advertising as a broad public promise.** A candidate exists only after identifier validation, so an ID predicate is always true or false and never unknown. That visible behaviour is load-bearing: an exact ID mismatch may exclude a damaged row without decoding it, and an ID-only match may return a damaged row as a confirmed filter match.
- **`error` and `filter-membership: unknown` are orthogonal and coherent.** `error` describes what is wrong or unavailable in the record; filter membership describes what that damage means for the current query. Neither subsumes the other. A damage row may carry both, but `filter-unknown-fields` must name only requested predicates that could not be evaluated.

The red station should be audited against this definitive matrix:

1. **Single typed source of truth.** Parse the request once into the typed `Filter`; validation, evaluation, canonical encoding, and fingerprinting accept that value rather than independently rereading raw arguments.

2. **Presence-preserving workspace input.** Prove three distinct typed states: field absent → `.any`; explicit `null` → `.none`; string value → `.exact`. An ordinary optional that collapses absent and null is not accepted.

3. **Workspace null journey.** `workspace: null` matches only records whose workspace is established absent. Omitting workspace matches any workspace. A literal task/path string such as `none applied` is never a null sentinel.

4. **Workspace unknown journey.** A damaged record whose workspace cannot be established evaluates workspace predicates as unknown, including `workspace: null`; it is not treated as absent.

5. **Frozen operator table.** Pin: ID exact; state exact closed enum; backend exact open identifier; task locale-independent canonical-caseless contains; workspace exact with `.any | .none | .exact`.

6. **AND truth table.** Exhaustively test all combinations of `true`, `false`, and `unknown` across at least two and three predicates: any false excludes; all true includes; no false plus at least one unknown includes as unknown.

7. **Known false dominates unknown.** A damaged task plus a definitely mismatching ID/state/backend/workspace is excluded, not surfaced as unknown.

8. **All unknown fields collected.** For an included unknown row, evaluate enough predicates to prove that none is false and return every requested predicate that is unknown, in fixed canonical field order.

9. **Only requested unknown fields named.** `filter-unknown-fields` never lists an unrequested field merely because the record could not decode it.

10. **Unknown vocabulary bounded.** The unknown-field set is a closed enum, duplicate-free, deterministically ordered, and included in the final encoded-row ceiling.

11. **ID is always decidable.** After candidate identifier validation, an ID predicate never produces unknown—even when the record is unreadable, undecodable, oversized, missing, or still initialising.

12. **ID-only damaged match.** An exact matching ID with no record-backed predicate returns the tagged damage row as a confirmed filter match, without `filter-membership: unknown`.

13. **ID mismatch short-circuit.** A nonmatching exact ID excludes a damaged candidate without requiring record decoding or task folding.

14. **Error plus filter uncertainty.** A damage row can coherently contain both its existing `error`/`detail` facts and `filter-membership: unknown` with the affected fields. Neither line disappears or is encoded as success.

15. **No filter-unknown line on ordinary matches.** Fully established matches omit the unknown marker rather than carrying an empty or misleading set.

16. **Closed state validation.** Every valid lifecycle state parses; typo, unknown case, whitespace variant, and invalid spelling are refused before enumeration. They never become honest-empty results.

17. **Open backend semantics.** A syntactically valid backend absent from current configuration is accepted and may match historical/foreign records. Current capability enumeration is not used as the filter vocabulary.

18. **Backend syntax and raw bound.** Empty, malformed, or over-limit backend inputs are refused by the backend identifier’s actual syntax rules—not by current-config membership.

19. **ID syntax validation.** Malformed, partial, case-altered, Unicode-lookalike, overlength, and noncanonical IDs are refused. A valid nonexistent ID produces an honest empty traversal.

20. **Empty task refusal.** Raw empty task search is refused before fingerprinting and enumeration because `contains("")` would silently remove the restriction.

21. **Transformation-empty task refusal.** If the selected canonical-caseless profile can transform a nonempty needle to an empty sequence, refuse it before fingerprinting and scanning.

22. **Raw input bounds.** Every string filter has a pre-transformation UTF-8 byte limit. Rejection occurs before expensive normalization/folding.

23. **Post-transform task bound.** The canonical-caseless task needle has an independent encoded-byte limit after normalization and full folding; expansion cannot bypass the request bound.

24. **Candidate task work bound.** Prove that each stored candidate’s raw task and transformed task have a hard maximum, derived from the existing pre-decode record-size limit and a tested transform-expansion bound. Candidate count alone is not accepted as the complete CPU/memory proof without this.

25. **Canonical-caseless fixtures.** Pin sharp S (`ß`/`SS`), Greek normal/final sigma, composed/decomposed equivalents, Cherokee case behaviour, combining sequences, and Turkic `I/İ/ı/i` under the chosen non-Turkic locale-independent profile.

26. **No ambient locale.** The same raw record and filter produce the same result under different process locales and user language settings.

27. **Raw-task matching.** Matching runs against the persisted raw task, never `task-display` and never an escape-decoded approximation of it.

28. **Match outside preview.** A task whose match lies beyond the bounded display preview is returned; tests state that `status` is required to inspect the exact match.

29. **Casefold-only visible mismatch.** A task may match through canonical-caseless equivalence even when the literal query is absent from `task-display`; this is documented rather than “fixed” by searching the rendering.

30. **Exact comparator definition.** ID, state, backend, and workspace use the exact representation stated by the contract. If “exact bytes” is intended, compare the decoded strings’ UTF-8 bytes rather than Swift canonical-equivalence `String ==`.

31. **Exact Unicode forms remain distinct where promised.** Precomposed/decomposed backend or workspace values, case variants, and different lexical path spellings do not collapse unless the chosen exact comparator explicitly says they do.

32. **Path comparison is lexical, not filesystem identity.** Symlink-equivalent paths, `.`/`..`, case-insensitive filesystem aliases, and canonically different spellings match only according to the persisted-workspace exactness rule; filtering does not silently resolve paths.

33. **Canonical filter encoding is typed.** Include schema/profile version, field tag, operator tag, presence tag, and length-delimited value for every predicate.

34. **Absent/null/value distinction in fingerprint.** `.any`, `.none`, `.exact("")` where syntactically allowed, and `.exact(path)` produce distinct canonical encodings.

35. **Task-only transformation in fingerprint.** Task contributes its canonical-caseless transformed bytes. Backend, workspace, ID, and state contribute exactly the bytes used by their exact comparators.

36. **Equivalent task filters share meaning.** Raw task needles that are canonically caseless-equivalent produce the same typed semantic filter and fingerprint.

37. **Different exact filters remain different.** `backend: Claude` versus `backend: claude`, distinct workspace byte sequences, distinct IDs, and distinct states produce different fingerprints.

38. **Field-boundary collision resistance.** Values containing delimiter-like bytes, embedded zeroes where representable, colons, commas, braces, and field-name text cannot collide across the length-delimited encoding.

39. **Field-order independence at input.** Equivalent requests whose argument keys arrive in different orders produce identical typed filters, canonical bytes, and fingerprints.

40. **Collision-resistant stable fingerprint.** Use a named stable digest over canonical bytes—or bind canonical bytes directly into the cursor’s existing integrity protection. Swift `Hasher`/`hashValue` and other process-randomized hashes are forbidden.

41. **Matching-profile identity.** The profile identifier names normalization algorithm, case-fold algorithm/profile, and Unicode data version. It is included in canonical encoding and cursor validation.

42. **Unicode-profile drift gate.** A toolchain/OS Unicode-table change without the matching-profile identifier changing fails a named test. A cursor from the previous profile is refused rather than resumed under new matching semantics.

43. **No table hash requirement.** Tests establish that a project-owned algorithm/data-version identifier is sufficient; hashing whole Unicode tables is not required unless the implementation cannot otherwise identify the data it uses.

44. **Cursor binds to filter semantics.** A cursor minted under one filter resumes only under an identical typed semantic filter and matching-profile version.

45. **Cursor mismatch refusal.** Changed, added, removed, null/absent-switched, exact-case-changed, or profile-changed predicates return the established `cursorInvalid` error before scanning.

46. **No raw query disclosure in cursor.** The cursor carries only the protected fingerprint/profile facts needed for validation, not plaintext task, workspace, or backend filter values.

47. **Examination budget charges attempts.** Every candidate whose record is decoded or whose predicate evaluation begins consumes the examination/work budget, including false, true, unknown, unreadable, undecodable, oversized, initialising, and vanished candidates.

48. **Advancement is not examination.** `advanced-this-page` increments only when the output cursor crosses a candidate: a false candidate is discarded and crossed, or a true/unknown row is appended and crossed.

49. **Unfitted rows are not crossed.** A true or unknown row that cannot fit the remaining row/byte budget is left before the cursor and does not increment `advanced-this-page`, even if evaluation work occurred.

50. **Unknown rows advance only after append.** An unknown row is never counted or crossed before its tagged row has been added successfully.

51. **Positive progress invariant.** Any response carrying `nextCursor` has `advanced-this-page > 0`, and the output cursor is strictly after the input cursor.

52. **Intermediate empty continuation.** A page may contain zero rows with a cursor only when one or more definitively false candidates were crossed. Its positive advancement count makes it observably different from the old stall.

53. **Final no-match result.** The final page of a finite unchanged no-match traversal has zero rows, no cursor, and a page-local advancement count reflecting only candidates crossed on that final call.

54. **Finite termination.** Repeatedly resume a filtered cursor over an unchanged finite root; each continuation strictly advances and eventually returns no cursor.

55. **All-damaged root.** With every candidate unknown, row/byte budgets govern like unfiltered listing; each row is tagged, appended before crossing, and no budget deadlock occurs.

56. **Mixed-budget stops.** Independently force row, encoded-byte, examination, and end-of-traversal stops; pin rows, cursor position, `advanced-this-page`, and which candidate remains next.

57. **Maximum row first.** A maximum-sized matching or unknown row at the start of a fresh page always fits under the previously proven final-wire row ceiling and cannot recreate a nonprogressing oversized-row stall.

58. **No-match examination ceiling.** A large root with no matches decodes/evaluates no more than the configured examination budget in one call.

59. **Filter does not add extra enumeration passes.** Each page performs the same single whole-root identifier enumeration and sort as shipped unfiltered listing; filter evaluation does not trigger a second list/sort pass.

60. **Enumeration cost stated honestly.** Tool/reference text says the examination budget bounds decoding/evaluation after candidate names are collected. It does not claim to bound directory enumeration, sorting, total request memory, or full-traversal work.

61. **Large-root benchmark.** Measure page latency and peak memory as directory count grows while examination budget remains fixed. The result is recorded so the pre-existing O(root) enumeration/O(root log root) sort cost cannot be mistaken for a bounded request.

62. **Repeated-page amplification benchmark.** Traverse a large no-match root through all continuation pages and record repeated enumeration/sort cost. This is accepted debt for the slice and supplies the threshold for a future durable-index deliverable.

63. **Weak-consistency page locality.** `advanced-this-page` is documented and tested as page-local evidence, never an exact total or history count. Insertions/deletions between pages do not retroactively change the reported value.

64. **AND combinations across all fields.** Exercise each pair and representative three-, four-, and five-filter conjunctions, including true/false/unknown mixtures.

65. **ID plus damage combinations.** ID mismatch excludes without uncertainty; ID match plus an unknown record-backed predicate includes as unknown; ID-only match includes as confirmed.

66. **Workspace null conjunctions.** `.none` combined with state/backend/task follows three-valued AND and distinguishes established absent from unavailable workspace.

67. **Historical backend journey.** Create a record under a backend absent from the current config and prove exact filtering still finds it.

68. **Real-wire unknown vocabulary.** Drive the real MCP binary and assert exact rendering of `filter-membership: unknown`, deterministic `filter-unknown-fields`, and coexistence with `error:`/`detail:` damage lines.

69. **Real-wire progress vocabulary.** Empty continuation pages and nonempty pages expose the exact `advanced-this-page` field, cursor, and final no-cursor semantics promised by the contract.

70. **Existing list invariants remain green.** Unfiltered listing, pagination, final-wire byte ceiling, display escaping/isolation, damage-row reporting, cursor root/version validation, and weak-consistency journeys remain unchanged when all filter fields are absent.

## Confidence & Gaps
The v3 design is buildable, not proven implemented. The remaining caveats are explicit: the examination budget begins after whole-root enumeration and sorting; matching-profile stability requires the declared profile identifier to be mechanically coupled to the Unicode data actually used; “exact” must use the same representation in evaluation and fingerprinting; and `error` plus filter uncertainty remain separate facts. I could not inspect the eventual `Filter` type, canonical encoder, digest choice, Unicode matching implementation, candidate-record size bound, `advanced-this-page` charging order, or the large-root benchmark. The red matrix must reach the real MCP path and not stop at unit tests of the evaluator.
