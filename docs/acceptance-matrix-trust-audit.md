# Is the acceptance matrix worth quoting?

**Audited 2026-08-12, on `verify-sweep` at `06065e9`.**

The matrix says 255 of 267 behaviours are verified. This document is about
whether that sentence means anything. The short answer: **the number is real,
and it is weaker than it looks.** Thirty rules were broken at the product site
and eleven of their rows stayed green.

Everything below was produced by running something, in this session. Nothing is
carried over from an earlier run.

---

## 1 · The number, re-established from scratch

The previous sweep's count lived in `.use-cases/verification-results.jsonl`,
which is gitignored and was deleted with its worktree. It was rebuilt here from
nothing:

```
uc verify --all --out .use-cases/verification-results.jsonl
  started  17:36:03     finished  18:00:38     24m 35s
  256 records written   255 pass   1 fail
```

`uc scan` then states it independently:

```
acceptance_claim : NOT_SUPPORTED — 255 of 267 behaviours verified
verified_local   : 255      unverified_local : 0
unbound          : 11       invalid          : 1
integrity_errors : 1
```

255 verified + 11 unbound + 1 invalid = 267. The one failing row is
`hands.a_model_bearing_cli_row_probed_as_row_model_is_proven`, which is
policy-blocked by the integrity error in §5 and cannot run at all.

---

## 2 · The real question: does a green row mean the behaviour holds?

A row is only worth its status if it would go **red** when the behaviour it
promises is broken. So thirty rules were broken **at the product site** — one
line each in `Sources/`, chosen to falsify a specific `observable_outcomes`
bullet — and each row's own verifier was run.

### Result

| | |
|---|---|
| Rules broken at the product site | **30** |
| Caught — the row's verifier went red | **19** |
| **Survived — rule broken, row stayed GREEN** | **11** |
| **Survival rate** | **36.7%** |

**More than one row in three did not notice its own promise being broken.**

### How the measurement was protected

The machine was shared with another agent's sweep (measured: load average 33,
44–51 concurrent processes in a sibling worktree). Under starvation a test can
fail for want of CPU, which would manufacture a **false CAUGHT** — the
dangerous direction, because it reports the matrix as honest when it is not.

So every mutation carries a green control on **both** sides:

```
  baseline (unmutated) → plant → run row → revert → post-check (unmutated)

  green, red,   green   CAUGHT         nothing but the mutation did it
  green, green, —       SURVIVED
  green, red,   red     INCONCLUSIVE   never counted as caught
```

- All 30 run **serially, one worktree, one at a time**.
- Every one of the 19 catches confirmed **green → red → green**.
- **0 inconclusive.**
- The serial run and an earlier parallel run agree on **all 30** — **0
  disagreements** — so the rate is not an artefact of machine load.
- `git status` clean after every single revert. Nothing was left planted.

---

## 3 · The eleven survivors

Each line below is a rule that was genuinely broken in `Sources/` while its row
reported success.

| Row | Verifier | Rule broken |
|---|---|---|
| `dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as` | `AConfiguredRowCannotChangeWhatRunsJourney` | The environment builder's protected-key filter deleted outright |
| `dispatch.observe.what_cowork_has_not_looked_at_says_so` | `UnestablishedFactsJourney` | Settlement inferred from transcript presence instead of read from the record |
| `dispatch.verdict.a_killed_worker_never_reads_as_success` | `AKilledWorkerIsNeverSuccessJourney` | Signal rule stops outranking a zero exit status |
| `dispatch.configuration.a_broken_file_is_refused_rather_than_guessed_at` | `ABrokenFileIsRefusedJourney` | Task-token check becomes substring matching, so a row loads that launches a worker with no task |
| `dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for` | `ProviderTests` | Default dialect flipped from OpenAI-compatible to Anthropic |
| `dispatch.profiles.a_project_asking_for_nothing_receives_nothing` | `ProfileTests` | An empty profile selection reaches every configured backend |
| `catalogue.an_endpoints_own_listing_comes_back_whole` | `ACatalogueIsWhatAnEndpointOffersJourney` | Model count announces every id while only some are rendered |
| `catalogue.narrowing_narrows_the_contact_and_not_just_the_answer` | `NarrowingACatalogueHappensBeforeTheNetworkJourney` | Undeclared arguments silently accepted instead of refused |
| `catalogue.the_snapshot_revision_identifies_the_row_it_answered_about` | `TheSnapshotRevisionIdentifiesTheRowJourney` | `model_args` dropped from the snapshot revision digest |
| `capabilities.a_row_never_contradicts_the_configuration_that_is_loaded` | `ACapabilityRowKeepsTheConfigurationsVerdictJourney` | Refusal reason replaced by a constant this tool invented |
| `hands.a_rejected_row_is_not_attempted` | `HandsProveABackendCanWriteAFileTests` | A rejected row asked about as `row/model` is dispatched anyway |

### The pattern, and it is not random

```
  capabilities + catalogue + hands      5 planted   5 survived   100%
  everything else                      25 planted   6 survived    24%
```

**Every mutation in the `capabilities` / `catalogue` area survived.** That is
the same area as the defect that motivated this audit — deleting every rejected
backend from `capabilities` left its row green. The cause is consistent: those
rows' tests **hand-build the values they assert on and check the rendering**,
while the rule being promised lives in a parser, a comparator or a decision
layer the test never reaches.

Three survivors are additionally weak for a second, structural reason: their
verifier is a **unit suite** (`ProviderTests`, `ProfileTests`,
`HandsProveABackendCanWriteAFileTests`), not a journey against the built
binary — weaker evidence by this repo's own doctrine in
`use-cases/verifiers/run.sh`.

**Fix the rows, not the rate.** A survivor means the row is badly written: it
can be satisfied without the behaviour being right. Escalating the model that
runs it would change nothing.

---

## 4 · Two gate defects, both confirmed here

**A · `swift test --filter <matches-nothing>` exits 0.** Reproduced directly:

```
$ swift test --filter ThisSuiteNameMatchesAbsolutelyNothingXYZ
warning: No matching test cases were run
$ echo $?
0
```

A renamed suite would produce a passing row for ever. **The good news: this is
currently latent, not active.** All 223 distinct filters in
`use-cases/verifiers/journeys.tsv` were checked against the 1462 tests the build
actually lists — **every filter selects at least one real test; zero dead
filters.** It is a trap that has not yet been sprung, and nothing in the harness
would report it if it were.

**B · `uc verify` on an unbound row exits 0 having proved nothing.** Verbatim:

```json
{"command":"verify","ok":true,"results":[],"errors":[],"exit_code":0}
```

with a **0-byte** results ledger. Success and proving-nothing are
indistinguishable except by counting `results`.

A third property, checked and **not** a defect: a start marker with no `end` is
a *supported* form — the tool infers the extent from the following declaration
(`swift_func_inferred`). `DispatcherTests.swift:884` is such a marker and binds
lines 885–904 correctly.

---

## 5 · The one integrity error — diagnosed, not fixed

```
DUPLICATE_BINDING_SLUG  hands.a_model_bearing_cli_row_probed_as_row_model_is_proven
```

The marker exists in two files. Both landed in the same commit (`9acab77`) — an
authoring slip. `journeys.tsv:249` names the **journey** as this row's prover,
so the stray is the unit-test copy. `uc unbind --dry-run` independently agrees,
naming exactly:

```
Tests/CoworkKitTests/HandsProveABackendCanWriteAFileTests.swift  lines 7-8
```

**The fix is deleting those two comment lines.** It was not applied: this sweep
is fenced out of `Sources/` and `Tests/`, and the fence held when tried. Until
it is applied this row cannot be verified, and the count's ceiling is 266.

---

## 6 · The eleven unbound rows

All eleven were already `lifecycle: planned`, so the matrix was not
overclaiming. What was missing was **why**. Each row now carries that reason as
a comment above it. No row content changed — the semantic hashes of all four
edited files are byte-identical to before, so no verification was invalidated.

| Verdict | Count | Meaning |
|---|---|---|
| Provable today, not yet wired | 6 | A real test already proves it; needs a marker pair and a `journeys.tsv` line |
| Not built | 3 | The behaviour does not exist in the product |
| No hermetic test possible | 1 | A live-demo row; must be verified as a performed demo |
| Unfalsifiable as written | 1 | Nothing about it can fail |

Three findings worth more than the tally:

- **`dispatch.start.an_accepted_dispatch_outlives_its_caller` contradicts
  shipped, verified behaviour.** It promises a resident station that owns
  dispatches after the caller leaves. Verified at `Sources/Cowork/main.swift`:
  `await registry.shutdown()` runs when the client's pipe closes, commented
  *"leaving without ending them would hand every live dispatch to nobody"*.
  There is no daemon or socket in `Sources/`. The **verified** row
  `dispatch.lifecycle.cowork_leaving_takes_every_worker_with_it` says the
  opposite. Both cannot be true of this build.

- **`dispatch.workspace.a_post_spawn_bookkeeping_failure_keeps_the_identifier_and_directory`
  describes the opposite of the code.** It promises the caller receives the
  identifier; `Dispatcher.swift` calls `observedLaunchFailure` and then
  `throw .fault(.spawn(why))`.

- **`dispatch.output.a_live_glimpse_belongs_to_wait_and_never_to_output` is not
  built.** `progressToken`, `ProgressNotification` and `Server.notify` appear
  **zero** times in `Sources/`.

Two of the six "provable today" rows are near-duplicates of already-verified
rows. Binding them would raise the count without raising coverage.

One caveat that must be repeated whenever
`dispatch.workspace.a_reclaim_that_cannot_proceed_safely_refuses_rather_than_falling_back`
is verified: both its tests call `Test.cancel()` when `hdiutil` cannot attach a
disk image, so on a machine without it the proof **skips** and the row reads
green having proved nothing.

---

## 7 · What a user can genuinely trust today

**Trust:**

- The 255 figure is real, reproducible, and was rebuilt from zero in 24m35s.
- The gate runs the **real built binary** over the same stdio a client uses. It
  is not a unit-test count wearing a costume.
- Nineteen of thirty deliberately broken rules were caught, each confirmed
  green → red → green. `dispatch.*` core mechanics — lifecycle, workspace,
  start, durability, enumeration, purge, standing, continuation, endpoint,
  invocation, launch, model, next_call, stream_json, output, monitor, session,
  credential — all caught their mutation.
- The matrix does not overclaim on what it has not proved: all eleven unproven
  rows were already marked `planned`.

**Do not yet trust:**

- **Anything in `capabilities`, `catalogue`, or `hands`.** Five of five
  mutations survived. A green row in that area is currently not evidence.
- **Any row whose verifier is a unit suite** rather than a journey.
- **The count as a coverage claim.** 255 rows verified is 255 rows whose
  verifier passed; on this sample, roughly one in three of those would still
  pass with its own rule broken.
- **`hands.a_model_bearing_cli_row_probed_as_row_model_is_proven`** — blocked,
  proving nothing, until the duplicate marker is deleted.

**The single most useful next action** is to rewrite the eleven survivors'
tests so they observe the *consequence* of the rule rather than a rendering of
it — starting with `capabilities` and `catalogue`, where the failure is total.

---

### Reproducing this

- Mutation definitions and per-mutation results: the audit's working files, one
  JSON record per mutation carrying the row, the site, the verbatim line
  replaced, the three exit codes, and the revert check.
- Filter audit: every `journeys.tsv` filter regex-matched against
  `swift test --list-tests` output (1462 tests).
- Mutations were planted in throwaway sibling worktrees, never in
  `verify-sweep`, and every worktree was verified clean after each revert.
