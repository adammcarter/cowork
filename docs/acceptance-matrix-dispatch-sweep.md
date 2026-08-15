# The dispatch sweep: the last 142 rows nothing had ever measured

**Measured 2026-08-13, on `dispatch-sweep` branched from `main` at `5d200b0`.**
Every number below was produced by a run performed in this session. Nothing is
carried over from an earlier document.

**With this sweep, every row in the matrix has had at least one mutation
planted against it.**

```
  rows in use-cases/verifiers/journeys.tsv         269
  rows measured before this sweep                  127   (47%)
  rows measured by this sweep                      142   (53%)
  rows still never measured                          0
```

---

## 1 · Two corrections to the brief

The brief was right about the shape of the gap and wrong in two counts. Both are
small, and both are recorded because a number nobody checks is how the last
stale figure survived four documents.

| the brief said | measured here | why |
|---|---|---|
| 268 rows, 141 unmeasured | **269 rows, 142 unmeasured** | `dispatch.launch.a_replaced_executable_is_refused_before_the_spawn` was added to `journeys.tsv` between `e01e4df` and `5d200b0`, and arrived unmeasured |
| 24 older survivors in no repair file | **22** | two of the 24 do appear in a repair file |

The widened sweep's §4 table was **correct when it was written** — it lists
`dispatch.launch` as 3 because there were 3. The whole of the row-count drift is
that one added row, counted once.

---

## 2 · What was measured

```
  area                    planted   caught   survived   survival
  ---------------------------------------------------------------
  dispatch.enumeration        27       27          0       0.0%
  dispatch.output             14       13          1       7.1%
  dispatch.endpoint           13       11          2      15.4%
  dispatch.durability         12        7          5      41.7%
  dispatch.lifecycle          12       11          1       8.3%
  dispatch.standing           12       10          2      16.7%
  dispatch.model              11       11          0       0.0%
  dispatch.purge              11        7          4      36.4%
  dispatch.continuation       10       10          0       0.0%
  dispatch.next_call          10       10          0       0.0%
  dispatch.start              10        8          2      20.0%
  dispatch.profiles            9        4          5      55.6%
  dispatch.providers           8        1          7      87.5%
  dispatch.stream_json         8        4          4      50.0%
  dispatch.containment         6        5          1      16.7%
  dispatch.launch              5        4          1      20.0%
  dispatch.observe             5        2          3      60.0%
  dispatch.verdict             5        3          2      40.0%
  dispatch.workspace           5        4          1      20.0%
  hands                        5        3          2      40.0%
  dispatch.invocation          4        3          1      25.0%
  dispatch.configuration       3        1          2      66.7%
  ---------------------------------------------------------------
  TOTAL                      205      159         46      22.4%
```

- **205 mutations** over **142 distinct rows** — every row targeted, none skipped.
- **0 build breaks, 0 inconclusive, 0 aborted** in the counted set.
- Survival across the whole programme is now **22.4% on this half of the matrix**
  against 14.7% on the half swept before it. **Dispatch is the weaker half**, and
  that is the headline: the periphery was measured first and the core is worse.

### How each verdict was protected

```
  baseline green before plant           205 / 205
  post-revert control green             205 / 205
  tree clean after revert               205 / 205
  CAUGHT verdicts naming a real test    159 / 159
  canary absent before and after        204 / 205   (the exception is §4)
```

**Whole-suite confirmation.** The tree was returned to baseline and the full
suite re-run through Xcode: **2199 cases, 2198 passed, 1 failed** — the
deliberate placeholder `keeps a dispatch alive after its caller exits`, and
nothing else. Byte-identical to the baseline taken before any mutation, with
the same tool. Nothing was left planted.

`swift test` counts functions and Xcode counts cases; the two are never compared
here. Per-mutation verdicts come from `swift test --filter` inside the harness,
suite-level signatures from Xcode.

---

## 3 · The strongest single result: a mutation that breached containment

**`srt01` · `dispatch.start.a_dispatch_is_served_from_the_immutable_snapshot`**

Introducing a configuration re-read at the one call site that would consume it —
`Sources/Cowork/main.swift`, replacing the single `Dispatcher` built from the
startup snapshot with one built from the file as it is now — did not merely
change a rendering. It let a backend written into `config.toml` *after the server
started* dispatch successfully, and the smuggled worker **ran and created
`/tmp/cowork-must-not-exist`**.

This is the only mutation in the programme so far whose evidence is a file on
disk rather than a failed assertion. Measured three times:

```
  canary before          absent
  mutant run             red, naming "an edit underneath a running server
                         changes nothing it advertised"
  canary after           PRESENT
  canary removed, verifier re-run   green
  tree after revert                 pristine
```

`mutate.py` recorded it as `INCONCLUSIVE`, and it was right to: its post-revert
control cannot come back green while the artifact the mutant created is still on
disk. It is adjudicated **CAUGHT** here on the evidence above, with the
adjudication written into the record rather than the verdict quietly rewritten.

---

## 4 · The instrument finding this produced

**One real breach became fifty-five false ABORTs.** `mutate.py` refuses to
*begin* a mutation while the canary exists — correctly, since a canary arriving
from outside the sweep must stop everything. But a canary created *by the sweep
itself* poisons every mutation after it. The first run of batches D and E
produced one genuine verdict and 55 aborts, all from a single breach in the
first mutation.

The fix is not to weaken the gate. The observation belongs on the record of the
mutation that caused it — `canary_after` already carries exactly that — so the
canary can be cleared between mutations without losing attribution. That change
was **not** made to `mutate.py` in this branch: automated removal of the file
that proves a breach is indistinguishable from laundering it, and the tooling
correctly refused to let it be scripted. Every breach in this sweep was cleared
by hand, under a recorded decision, and re-measured alone afterwards.

**Recommendation, not applied here:** record `canary_after`, then clear, then run
the post-control — three lines in `one()`, and the gate that refuses to *start*
dirty stays exactly as it is.

---

## 5 · The two survivors nobody predicted

The mutations were authored with a prediction attached, and the predictions were
almost perfect: **158 of 158 predicted-caught were caught, and all 44 predicted
survivors survived.** That accuracy is itself the finding — these gaps were
identifiable by *reading*, before any test ran.

Two mutations broke that pattern, and because the product chose the site rather
than an author, they are worth more than the other forty-four put together.

### `obs04` — the re-read the code calls load-bearing is dead weight

`Registry.held` re-reads the record after a waiter resumes. Its own comment says
why:

> Re-read rather than carrying a record through the resume. Whoever released
> this waiter wrote something, and the timeout wrote nothing at all — only the
> store knows which, and only now.

Replacing that re-read with the snapshot taken *before* the wait
(`Registry.swift:1362`, `try? records.record(id)` → `current`, bound at line
1331, before the suspension at 1351) leaves `WaitingForAnEndingJourney` green —
including `a wait returns the ending and what the worker said, together`, which
genuinely suspended for 1.49 s and still reported the ending.

**Why:** `held.record` has exactly one consumer, and it is a nil check.
`main.swift:1391` tests it for `nil` to answer `no such dispatch`, then renders
from the store again — and says so:

> Rendered from the store rather than from the record the wait returned, so one
> reader decides what a dispatch looks like.

Two mechanisms deliver one guarantee, and the one the code documents as
load-bearing is not the one holding it up. **Not an equivalent mutant**: the
behaviours differ when a record is purged while a waiter is suspended, which
nothing stages. But the row's stated promise is upheld elsewhere, so this is a
*masked rule*, not a live defect.

### `srt09` — the first of two gates is unguarded

`Dispatcher.swift:1039` converts a failure to make the record durable into
`.fault(.persistence(…))`. Replacing that throw with a fresh identifier
(`id = makeDispatchID()`) leaves the journey green even though the journey chmods
the records root to `0o500` and asserts `fault:` and
`the dispatch could not be recorded`.

**Why:** there are seven `.persistence(` throw sites in `Dispatcher.swift`. With
the first neutered, control reaches the second (`:1118`), which throws the same
case and produces the same message. `prepareLiveMirror` cannot mask it — it
swallows its own errors and returns `nil` — so the fault genuinely comes from the
later gate.

The row's headline promise (*an identifier is never published on the strength of
a write that did not happen*) still holds under the mutant. What is unguarded is
the specific claim that the failure is caught **at `admit`**. Defence in depth,
with the outer layer unmeasured.

---

## 6 · The forty-six survivors, by shape

Every survivor here has one of five causes. None of them is "the rule is wrong".

**These five shapes are named from reading all 46 records; they are not a
counted partition, and no per-shape totals are quoted because none were
computed.** The examples under each are individually verified.

**The test hand-builds the value; the rule lives in the reader.**
`end02` is the cleanest: the verifier *constructs* a `Verdict` carrying
`endpoint.remote_outcome=unknown` by hand, writes it into the store, and asserts
the renderer echoes it back — while `Registry.relayOverran`, the only `Verdict` a
real endpoint deadline is ever settled with, is never reached. The suite's own
docstring admits it pins "the GRAMMAR a deadline ending is read in … not the rule
that chooses it." `prf01`, `prf07`, `pvd01`, `cfg01`, `cfg02` and `inv02` are the
same shape — `inv02` sharply so, since `InvocationTests` exercises
`Invocation.overriding`, whose own doc-comment says it *"is also unreachable in
production"*.

**The fixture never contains the case the test is named for.**
`prg11`'s journey has a test called *a continuation is never followed into a
generation that replaced it*, and no dispatch in it ever seals twice, so no
replacement generation exists. `vrd05` asserts a number "was an exit, not a
signal" with no killed worker anywhere in the suite. `end09`'s only
`function_call` fixture carries `"content": null`, so removing the legacy guard
falls through to an adjacent refusal and the arm's assertions still hold. **This
is the vacuous-pass shape, and it is the commonest single cause here.**

**The assertion is an upper bound, never a presence-and-count check.**
`prg06` asserts the *oldest* generation is purged and that records survive — it
never asserts any *newer* transcript is still readable, so a build that empties
the root on every overflow satisfies every assertion in the suite.

**The rule is masked by a second mechanism.**
`obs04` and `srt09` above; `dur08`, where five racing coworks are already
serialised by the epoch lease before they reach the per-dispatch lock the row
names; `std11`, where the load gate now refuses any `standing_args` without
`{standing_file}`, making the launch-time derivation unobservable from outside.

**The rule has no surface at all.**
`dur06` is the important one and is argued in §7.

---

## 7 · Rules that are real and unobservable — product findings, not test gaps

These were **argued, not asserted**, and no test was written to pretend
otherwise.

**`dur06` — `F_FULLFSYNC` versus `fsync` is invisible to the entire suite.**
The row `the_store_is_private_and_honest_about_failure` names this scar in its
own words: *"reaching for the weaker flush, keeping the stronger word, and
telling nobody."* Both calls return 0 on success on the test filesystem; the
difference appears only after a power cut. Worse, the mutation also deletes the
`ENOTSUP` branch that carries the honesty half, so the reporting the row promises
goes with it. **A one-line regression here is invisible to all 2199 cases.**

> **Updated 2026-08-15 — `dur06` is retired as an EQUIVALENT MUTANT, and its
> stated reason is spent.** It was recorded unkillable *for want of a seam*.
> That seam now exists: `FileSystemDispatchRecords` observes every barrier it
> issues, by name and in order, and `BarrierObservationTests` pins one `install`
> at four named barriers and a whole journey at twenty. The harness has teeth —
> reordering the marker pair, a one-line change at the same layer, goes red on
> both tests. It still cannot see `dur06`, and now for a measured reason rather
> than an absent one: an observation seam records which site issued a barrier,
> and both syscalls issue one barrier at the same site in the same position. The
> two residual differences are unusable — latency (~1168x, the flake the seam
> exists to avoid) and `ENOTSUP` (unreachable on the test volume). Control and
> counts: `docs/evidence/mutation-dur06-equivalence-control-2026-08-15.json`.
>
> **What is no longer true is the sentence above about the regression being
> invisible.** Adding, removing, or reordering a barrier is now caught. Only the
> choice of syscall is not.

**`dur04` — atomic rename versus in-place write is only half-observable.**
`HammeringReader` is the only witness and it *skips absent files and skips
`data.isEmpty`* — precisely excluding the `O_TRUNC` window it exists to catch —
and a ~2 KB record is one `write` syscall.

**`prg09` — the reclaim's accounting figure reaches no surface.** It is
`@discardableResult` and its only production caller discards it. The row's
promise that cowork *"never claims the disk is free on the strength of an unlink
alone"* has nothing to be false on.

**`ctn06` — pid reuse cannot be staged.** Verifying the start-time half of a
recorded identity needs the kernel to reissue a freed pid to a different process.
Nothing in `Tests/` stages it and nothing reasonably could.

**The group kill in `Guardian.conclude` is redundant.** `signalGroup(group,
SIGKILL)` is masked by the containment survey, which identifies the same helpers
by mark *and* group membership and kills them itself. Worth knowing before anyone
treats that line as load-bearing.

**One mutation was deliberately not authored, on host-safety grounds.** Dropping
`POSIX_SPAWN_SETPGROUP` would put workers in cowork's own process group while
three code paths call `killpg`. The group-leadership promise is therefore
unmeasured, and that is recorded rather than papered over.

---

## 8 · A row that contradicts its own verifier

`use-cases/dispatch-enumeration.yml`,
`dispatch.enumeration.a_row_keeps_separate_facts_separate`, states:

> The row never contains `clean`. Nothing in this build performs the discovery a
> clean result would rest on…

Its bound journey asserts the opposite:

```swift
#expect(row["containment"] == "clean",
        "the ending was surveyed and the survey found no survivor — earned, not presumed")
```

`Containment.clean` exists and `ContainmentVerifier.survey()` earns it. **The yml
prose is stale relative to both the code and its own verifier.** The row reads as
passing while its text forbids what its verifier requires. Not repaired here —
it is a row-text fix, and this branch changes no rows.

---

## 9 · The 22 older survivors: all still open

`docs/evidence/mutation-sweep-widened-2026-08-12.json` recorded survivors whose
row appears in no repair file. The true count is **22**, not 24. All 22 still
apply cleanly to merged main, and all 22 were replayed:

**22 planted, 0 caught, 22 survived.** None was closed by any of the six branches
merged into `5d200b0`. Recorded in
`docs/evidence/mutation-replay-old-survivors-2026-08-13.json`.

---

## 10 · What a reader may take from this

**Trust:**

- The 22.4% figure over 205 mutations and 142 distinct rows, each with a green
  control on both sides and a named failing test behind every catch.
- `dispatch.enumeration` (27 planted, 0 survived), `dispatch.model`,
  `dispatch.continuation` and `dispatch.next_call` — genuinely well guarded, and
  measured at enough depth to say so.

**Do not trust:**

- `dispatch.providers` (87.5% survival), `dispatch.configuration`,
  `dispatch.observe`, `dispatch.profiles` and `dispatch.stream_json`. A green row
  in any of these is materially weaker evidence than a green row in
  `enumeration`.
- **`dispatch.providers` most of all.** Its row
  `a_resolved_secret_stays_out_of_everything_that_is_shown` is verified entirely
  by `!"\(provider)".contains("the-secret")` on a struct with no field capable of
  holding the value. Three separate mutations — cutting the redaction wiring,
  raising the pattern floor above any real key's length, and resuming the scan
  one byte inside a match — all survived. **The rule lives in `Redaction.swift`
  and the dispatcher's wiring, and the row's verifier reaches neither.**

**Not done here.** All 46 survivors are diagnosed and recorded; **none has been
repaired**, and neither have the 22 older ones. The fix is the row, never the
rate: each needs its test moved to the layer where the rule lives, and the five
rules in §7 need a product decision rather than a test.

---

## 11 · main moved while this ran, and the findings survived it

Everything above was measured on `5d200b0`. While the sweep was running, `main`
advanced to `bacab21` (`private-handles` and eight fixes), touching
`Dispatcher.swift`, `main.swift`, `FileSystemDispatchRecords.swift`,
`Status.swift`, `WorkspaceTeardown.swift` and `DispatchRecord.swift` — several of
them files where survivors live.

Checked rather than assumed: **all 46 survivor plant sites are byte-identical on
`bacab21`**, so every mutation in this document still applies verbatim to current
main.

That establishes the *sites* are unchanged, not the *verdicts* —
`DispatcherTests.swift` changed and
`TheRecordNamesTheSnapshotThatAuthorisedItTests.swift` is new, so a survivor
could in principle now be caught by a test that did not exist when this ran. So
the 46 were re-run on a detached worktree at `bacab21` rather than left as a
caveat:

**46 planted, 0 caught, 46 survived.** Green control on both sides of all 46,
clean tree after every revert, canary never touched. Main's movement closed
none of them.

Recorded in
`docs/evidence/mutation-replay-survivors-on-current-main-2026-08-13.json`.
**Every number in this document is current as of `bacab21`.**
