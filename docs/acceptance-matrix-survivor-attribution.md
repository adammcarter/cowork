# The 46 open survivors: what they actually were

**Measured 2026-08-13, on `survivors-2` branched from `main` at `f5d6bf4`.**
Every number below was produced by a run performed in this session.

**Xcode MCP was down for the whole of this task** — the service restarts, reports
`Open workspaces: none`, and the bridge returns nothing at all. The CLI was used
throughout under explicit authorisation. `swift test` counts test FUNCTIONS and
Xcode counts CASES; **no number in this document is compared against any Xcode
number**, including any quoted for `main` elsewhere.

---

## 1 · The finding, before any test was written

A survivor is not always a hole. The sweeps score each mutation against **its own
row's verifier**, so a rule defended somewhere else in the repo reads as
unproven. Nobody had asked the prior question: *does anything, anywhere, notice?*

So each of the 46 was planted and the **whole suite** run against it — 46 runs,
serial, in a worktree isolated at `f5d6bf4` that nothing else touched.

```
  attribution gaps   19   something else already caught it; the row's
                          verifier is pointed at the wrong thing
  real holes         26   nothing anywhere in the repo went red
  unplantable         1   hnd20 — see §4
  ─────────────────────
                     46
```

**Forty per cent of the backlog was never a coverage gap.** That was established
in under three hours of machine time and it is cheaper than writing a single
test, which is the whole argument for doing it first.

### It also caught a false catch

`std11` was credited as an attribution gap on `refuseOccupiedRepair()` **alone** —
one of the six named load-sensitive flakes. A starved test manufactures a false
CAUGHT, and that is the dangerous direction: it turns a real hole into a gap
nobody then repairs. It is recorded here as a **real hole**, and the raw record
keeps the flake verbatim so the downgrade is visible rather than quiet.

Re-adjudicating all 46 against the full six-flake list moved exactly one verdict.
The two flakes named late in the task appear in no result at all.

---

## 2 · What the repairs closed

```
  open before        46
  closed             25      proved by planting the mutation again and
                             watching a NAMED test go red
  still open         20
  unplantable         1
  ───────────────────────
  survival over the same set:  46/46 (100%)  ->  20/45 (44.4%)
```

Every one of the 25 is `CAUGHT` under `scripts/mutate.py`, unmodified, scoring
against the row's own verifier read from `journeys.tsv`.

```
  baseline green before plant          46 / 46
  post-revert control green            45 / 45
  tree clean after revert              45 / 45
  CAUGHT verdicts naming a real test   25 / 25
  canary breaches                      none
  build breaks / inconclusive          0 / 0
```

Whole suite after every mutation was reverted: **852 + 789 test functions,
exactly one failure** — the deliberate placeholder, and nothing else. Baseline on
the same tree with the same tool was 830 + 784. **Twenty-seven test functions
added.**

### The three shapes that were closed

**A rule watched in one direction only.** All four arms of
`AnOutputCursorNamesItsGenerationJourney` were REFUSALS, so the branch that
*serves* a matching generation was never taken; inverting the comparison left
every one of them green. The same shape sat in
`AContinuationIntoPurgedBytesEndsHonestlyJourney`, where both tests delete the
generation before resuming — so their `purged` answers could not be told from a
build that refused every continuation. Both now carry the positive control.

**A fixture that never contained the case its test was named for.**
`AnExitStatusBecomesAStateJourney` asserted a number "was an exit, not a signal"
with no killed worker anywhere in the suite. `AVerdictSaysWhatItIsWorthJourney`
promised a declared verdict is worth more than a guessed one, and both its
workers declared nothing. `AToolCallIsAContinuationAndNeverAnAnswerJourney` had a
text-and-`tool_calls` payload and no text-and-`function_call` beside it — so the
legacy half of the rule was unguarded while the modern half was watched.

**An upper bound standing in for presence and count.**
`ThePurgedDispatchIsStillOrdinaryHistoryJourney` asserted the oldest generation
went and never that the newer ones stayed, so a build that emptied the whole root
on every overflow satisfied it. It now asserts exactly one of four was reclaimed
and that the run which *caused* the overflow can still be read.

`RecordOutlivesItsWriterJourney` was changed rather than added to: its hammering
reader folded ABSENT and EMPTY together, and a record file that is present and
zero bytes is precisely the window an in-place write opens and an atomic rename
cannot produce.

---

## 3 · Rules that are real and unobservable — product findings, not test gaps

These were **argued, not asserted**. No test was written to pretend otherwise.

**`A11` is an equivalent mutant, and there is nothing to write.** Swapping the
`Bool` and `Int` decode probes in `TOML.swift` changes no input's outcome, for
two independent reasons. `prepend_exe_dir_to_path` is in
`Configuration.cliKeysNotYetBuilt` and the reader never inspects the value, so
there is no effect to assert; and decisively, the vendored `swift-toml` decoder's
`decode(Int.Type)` goes through `decode(Int64.self)`, which is
`guard case .integer(let i) = value else { throw typeMismatchError }` — a TOML
boolean throws on the `Int` probe, so probing `Int` first is a no-op for every
input. The ordering is worth keeping against a future decoder swap;
`TOMLTests.swift:16` is the guard if one ever lands.

**`D06`'s refusal side can never fire.** `foldedTaskBytes = taskBytes * 3`, and
the maximum expansion of the pinned profile is exactly 3.0 — attained by `U+0390`,
`U+03B0`, Hangul LVT syllables and the musical symbols. So
`folded.count <= 3 x raw <= 6144` always, and `Refusal.taskOversizedAfterFolding`
is unreachable as the code stands. Only the equality is reachable, which is the
mutation's boundary, so the row is closed — but no test for "a needle over the
folded bound" can exist. **Making that refusal reachable is a product change:
lower `foldedTaskBytes` below `taskBytes * 3`.**

**`end02` has no seam at all.** `superviseRelayDeadline` sleeps
`ExecutionBound.default.total` — one hour, hardcoded — and `relayOverran` is a
`private static let` inside `public actor Registry`. `Registry.init` exposes
`records`, `owner`, `outputRoot`, `sealedCeiling`, `sealedAge` and `teardown`,
and **none of them feeds that bound**. The row's suite says so in its own
docstring: it pins "the GRAMMAR a deadline ending is read in ... not the rule that
chooses it." Two of the three endpoint endings — `relayCancelled` and
`relayAbandoned` — are proved end-to-end by
`CoworkStoppedWaitingIsNotTheProviderStoppingJourney`. The third cannot be, and
closing it honestly needs a product change, not a test.

**`C10` survives for a reason nobody predicted.** The two terminal events do not
race — they both fire in every ordinary run, `Guardian.swift:1081` calling
`stopReading` behind the EOF handler. The mutant survives because
`CaptureRing.finish` is **itself** first-wins (`OutputCapture.swift:304-309`), so
a second terminal event is absorbed downstream and the sealed page still reads
`end: eof`. Any journey assertion would be green under both builds. A unit test
at the deciding layer is in `AReadFaultIsNotAnEndingTests` — **but
`journeys.tsv` binds one row to one suite, so it does not move this row's score.
That is a matrix decision and it is deliberately left open.**

---

## 4 · What was NOT reached, named plainly

**Twenty of the 46 are still open**, and they are not the easy ones left for
later — they are the ones whose repair is blocked on something.

```
  argued equivalent / unobservable   A11  D06(refusal side)  end02  dur06  prg09
  needs a matrix decision            C10  lif07  inv02*  hnd20
  defended elsewhere, row's own
    verifier structurally cannot
    see it                           ctn06  dur02  dur08  dur12  lau01  wsp05
                                     prg02  hnd24
  not attempted this session         B01  B05  C09  C11  D12  std11
```

\* `inv02`'s repair IS written and CAUGHT; it is listed here because the rule's
real home is `ChildEnvironmentTests`, which the matrix does not name for this row.

**`hnd20` could not be planted at all.** Its recorded `find` string,
`let revision = Capabilities.snapshotRevision(of: configuration)`, appears
**twice** in `Hands.swift` (`:153` and `:336`), so `mutate.py` aborts before
planting. Its repair is written and compiles, but **it has not been proved
against its mutation and is not counted among the 25.** The evidence file needs a
disambiguated `find`.

**`B01` survived its own repair.** The author flagged the risk in advance: the
fixture rests on the final generation being byte-identical in size to its
predecessors, and asserts that as an explicit premise. It did not hold. `B02`,
built the same way, was caught.

**Six rows were never attempted** — `B01`, `B05`, `C09`, `C11`, `D12`, `std11`.
`D12` and `C11` are worth a second look before anyone writes a test for them:
both already have a test that *looks* built to catch their mutation, and both
survived it. A test that survives the mutation it was written to catch is a proxy,
and finding out why is worth more than adding a second test beside it.

---

## 5 · An instrument finding, at my own expense

The first attribution sweep was run in the same worktree where repairs were being
authored. **Thirteen of its results came back `BUILD_BROKE`** — not because any
mutation broke the build, but because the test files were being edited underneath
it while it compiled.

Those thirteen were discarded and re-measured in a worktree detached at `f5d6bf4`
that nothing else could touch. The salvage argument for the sixteen kept from the
first run is stated rather than assumed: **an added test can only create a false
attribution gap, never a false real hole**, so every `REAL_HOLE` from that window
stands, and every `ATTRIBUTION_GAP` was checked to name a test that pre-existed
the session.

**A measurement worktree must be isolated from the work it measures.** That is
now the second instrument finding this programme has produced from a sweep
reporting a fact about itself rather than about the code.

---

## 6 · Replayed on current main

Main moved to `5959c31` during this task, carrying four product fixes. The
branch was rebased onto it — **clean, no conflicts** — and **all 46 mutations
were planted and rescored again on the rebased tree** rather than quoting numbers
from a base that no longer exists.

```
  verdicts that moved between f5d6bf4 and 5959c31      NONE
  on 5959c31         25 CAUGHT   20 SURVIVED   1 unplantable
  whole suite        858 + 816 functions, exactly one failure —
                     the deliberate placeholder, and nothing else
```

The attribution split in §1 is measured at `f5d6bf4` only. It is the cheaper
half of the work to redo and nothing in the product fixes touches the suites that
did the catching, but that is an argument rather than a measurement, and it is
labelled as one.
