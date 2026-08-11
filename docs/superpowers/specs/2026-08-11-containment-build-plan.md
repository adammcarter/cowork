# The containment build plan — settled surveys, earned `clean`, honest delivery

2026-08-11 · branch `containment` · worktree `/Users/adamcarter/repos/cowork-v2-containment`

The red set is committed: rows, skeletons, and failing tests. This plan orders
the build. Every task names its red test(s), the files it touches, and the
command that proves it. **Scope**: ADR 022 clauses 6–12 in-process. **Out of
scope, stated**: clauses 3–5 and 13 (death pipe, out-of-process guardian,
station replay) — the SIGKILL gap stays, and the rows say so out loud.

Baseline before this slice: 549 tests / 67 suites / 9 deliberate issues.
After the red set: 573 tests / 69 suites; 7 `unimplemented()` placeholders
remain untouched, the two GuardianRun placeholders are now real red tests.
Target after this plan: everything green except the 7 untouched placeholders.

## The skeletons already in place (do not re-decide these)

- `Sources/CoworkKit/ProcessDiscovery.swift` — the seam (`livePIDs`,
  `identity(of:)`, `mark(of:)`, `signalIdentified`), `ProcessStartTime`,
  `ProcessIdentity`, `MarkReading`, `SpawnLedgerEntry`, `ContainmentVerifier`
  (`survey()` returns `.unchecked`, deliberately), and `RealProcessDiscovery`
  (throws `Unbuilt` from `livePIDs` so a wired-but-unbuilt survey faults
  rather than reporting a clean nobody earned).
- `Containment.clean` exists (RecordDurability.swift), is mapped in
  Status.swift's switched init, persists through the store, and renders — the
  arrival-green guards pin all of that already.
- `FinalStatus.Delivery` (`complete | fault | undetermined`) exists with the
  explicit init defaulting `delivery: .undetermined`; `Guardian.init` accepts
  `discovery:` and stores it unused.
- The liveness contract is written on the protocol: `identity(of:) == nil`
  means gone, zombies included; **never `kill(pid, 0)`**, which reports
  zombies alive and would false-fault every dispatch cowork ever ends.

## Ordered tasks

### 1. Verify `proc_pidinfo` zombie semantics empirically — FIRST

An un-reaped leader must read as gone through the real seam, or every
dispatch false-faults on its own corpse. Before wiring anything: spawn a
child, let it exit, do NOT reap, call `proc_pidinfo(PROC_PIDTBSDINFO)` and
record what it returns for the zombie (scratch program, not committed). If a
zombie returns data rather than failing, `RealProcessDiscovery.identity(of:)`
must detect the zombie state (`pbi_status == SZOMB`) and return `nil` for it.
This is an empirical unknown the planner could not settle; the arbiter in the
suite is `GuardianRunTests/a plain run earns a clean containment`, which stays
red (false-fault) if this is wrong.

- Red test (arbiter): `GuardianRunTests` › `a plain run earns a clean containment`
- Files: scratch only, then `Sources/CoworkKit/ProcessDiscovery.swift`
- Verify: `\swift test --filter GuardianRunTests 2>&1 | tail -20`

### 2. Implement `RealProcessDiscovery`

`proc_listallpids` for `livePIDs()`; `proc_pidinfo(PROC_PIDTBSDINFO)` for
`identity(of:)` (start time = `pbi_start_tvsec/tvusec`, group, parent; task 1's
zombie rule); `sysctl KERN_PROCARGS2` for `mark(of:)` — a read failure is
`.unreadable`, never `.unmarked`; `kill(pid, sig)` for `signalIdentified`.
The mark key is `ChildEnvironment.dispatchMark`, matched **exactly**
(`COWORK_DISPATCH_ID=<id>`, whole value).

- Red tests (become meaningful, stay red until task 4): the three real-process
  survey tests in `GuardianRunTests`
- Files: `Sources/CoworkKit/ProcessDiscovery.swift`
- Verify: `\swift build && \swift test --filter GuardianRunTests 2>&1 | tail -20`

### 3. Implement `ContainmentVerifier.survey()`

Scan → identity-check → signal → **fresh full rescan** → verdict. The union:
a pid is this dispatch's when (a) its mark equals the exact dispatch id, or
(b) a ledger entry's pid AND start time both match, or (c) its identity's
group is the dispatch group. Identity-check before every signal. Rescan with
a bounded retry (~100ms total) before concluding `fault` — kill-to-ESRCH
latency is unmeasured. Any thrown discovery call → `fault`. A process the
union does not identify is never signalled, whatever its mark readability —
clause 11's narrowness is a refusal, not a shrug.

- Red tests: all twelve in `ContainmentVerifierTests` (file = suite):
  clean-earned, sequence-positive, bounded fault, kill latency, scan fault,
  ledger catch, group catch, exact-mark refusal (parameterised ×3), stale
  start-time refusal, unreadable-stranger refusal, zombie leader, stale-list
  (R2)
- Files: `Sources/CoworkKit/ProcessDiscovery.swift`
- Verify: `\swift test --filter ContainmentVerifierTests 2>&1 | tail -20`

### 4. Wire the guardian: ledger at spawn, `verifying` phase, survey in conclude

- `start()` (~429–441): after the spawn, record `SpawnLedgerEntry(pid,
  identity(of: pid).started)` through the discovery seam. No periodic
  observer in v1 — the spike proved a 2µs setsid outruns any poll; the mark
  scan is the backstop.
- New phase `verifying(Identity, ...)` in the `Phase` enum. `conclude`
  becomes: `signalGroup(SIGKILL)` and the transition into `verifying` in ONE
  turn with no suspension; then `await verifier.survey()` (the zombie leader
  still reserves the group id — the survey runs **between killpg and reap**);
  then reap, harvest, `.reaped` — with the surveyed containment, downgraded
  to `.fault` if the reap itself failed, and left `.unchecked` when
  `discovery == nil`.
- `awaitingSomebodyElsesEnding()` (Guardian.swift ~980, the one
  non-switch phase read): treat `verifying` like `terminating` — wait, never
  answer the provisional `unchecked`. Callers of the synchronous `conclude`
  (`terminate`'s `.exitObserved` arm, `settled`'s) become async across the
  survey; the phase entered before the first await is what keeps the one-reap
  invariant.
- Doctrine comment at the old `conclude` containment site is already
  rewritten; delete the stale `var containment = Containment.unchecked`
  reasoning as the wiring replaces it.

- Red tests: `GuardianVerifyingPhaseTests` (all six red ones: clean on
  terminate, clean on own exit, killpg→scan→reap ordering, throwing survey
  reaps + faults, stalled-survey concurrent terminate, exit-zero-beside-
  survivor) and the three real-process tests in `GuardianRunTests` (plain
  clean, R9 escapee, R1 neighbour)
- Guard that must stay green: `GuardianVerifyingPhaseTests` › `a prevented
  launch stays unchecked`; every pre-existing `GuardianPhaseTests` test
  (exactly-one-reap, no-signal-after-reap)
- Files: `Sources/CoworkKit/Guardian.swift`
- Verify: `\swift test --filter "GuardianVerifyingPhaseTests|GuardianPhaseTests|GuardianRunTests" 2>&1 | tail -20`

### 5. Inject the discovery on the Dispatcher

Mirror `control`: `discovery: any ProcessDiscovery = RealProcessDiscovery()`
on both Dispatcher inits, passed into every `Guardian` it builds. The paths
that keep `unchecked` need no code: endpoint (`Registry.observed(_:endpoint:)`
at Registry.swift:611–619), `settleWithoutAWorker` (~1694), prevented launch
(Guardian.swift `.notSpawned`/`.preventedBefore` arms), owner loss (ADR 018
clause 16).

- Red tests: the journey movements in task 7 depend on this; unit-level, the
  two promoted GuardianRun delivery tests reach the registry through the
  Dispatcher and will show `clean` containment on their records as a side
  effect
- Guards that must stay green: `AnEndpointAnswerBecomesTheTranscriptJourney`
  (`containment: unchecked`, line ~123), `OwnerLossEndsCancelledJourney`
  (line ~78), `GuardianVerifyingPhaseTests` prevented-launch guard
- Files: `Sources/CoworkKit/Dispatcher.swift`
- Verify: `\swift test 2>&1 | tail -5`

### 6. The delivery state: capture, carry, judge

- The one-shot writer (`Guardian.deliver(_:to:)`, the `Thread`): settle its
  outcome into a shared, locked slot instead of discarding it — `complete`
  when every byte was written and the handle closed, `fault` on EPIPE or a
  short write. Style precedent: `SessionInput`'s settlements.
- `conclude`: after the reap the child is gone, so a blocked write resolves
  promptly — await the writer's settlement briefly (bounded); pass it into
  `FinalStatus(delivery:)`. Only a writer that genuinely cannot answer inside
  the bound is `undetermined`. This bounded post-reap await is what makes the
  promoted tests non-flaky; that is the whole reason the state is
  three-valued.
- Registry verdict wiring (`observed(_:exit:)` → `Self.verdict`): a run whose
  task travelled by stdin and whose delivery is not `complete` cannot be
  `succeeded` — it ends `failed` with diagnostic **`task.delivery=fault`**
  (exact string; the row and the red test both pin it), or
  `task.delivery=undetermined` for the unanswerable case. Absent evidence is
  never filled in with success (ADR 001 clause 7). A worker with no task
  bytes delivers `complete` by definition.
- Row: `dispatch.lifecycle.a_task_the_worker_never_took_is_not_a_success`.

- Red tests: `GuardianRunTests` › `the reap carries what became of the task
  hand-over` (parameterised ×3), › `never reports success for a partly
  delivered task`, › `fails only the dispatch whose oversized task went
  unread`
- Files: `Sources/CoworkKit/Guardian.swift`, `Sources/CoworkKit/Registry.swift`
- Verify: `\swift test --filter GuardianRunTests 2>&1 | tail -20`
- Landing this takes the deliberate-issue count 9 → 7.

### 7. The deliberate movements — six pins of the no-clean world (R3)

Each is a currently-green test that must be updated **in the same commit** as
the behaviour that moves it, one row each, nothing else moves:

1. `Tests/CoworkTests/UnestablishedFactsJourney.swift:56–63` — the settled
   half asserts `containment: unchecked` and `!contains("clean")`. Becomes:
   settled reads `containment: clean`; the no-clean sweep is deleted (its
   premise — nothing can earn the word — is the thing this slice ends). The
   live half (`containment: pending`) does not move.
2. `Tests/CoworkTests/ReadingBackWhatTheWorkerSaidJourney.swift:67` — the
   `containment: unchecked` expectation on a finished CLI dispatch becomes
   `containment: clean`.
3. `Tests/CoworkTests/DispatchToolTests.swift:564` — same movement; the
   test's name (`status says what nobody has checked rather than leaving it
   out`) should move to a path that still earns `unchecked`, or assert
   `containment: clean` with the comment rewritten.
4. `Tests/CoworkTests/ARowKeepsSeparateFactsSeparateJourney.swift:40–70` —
   **the pin the risk register missed, found in planning.** The
   real-dispatch listing test asserts `containment == "unchecked"` and
   `!page.raw.contains("clean")`; both move to `clean`. The PLANTED-record
   test at lines ~72–108 does NOT move — its records are written with
   `unchecked` by the test itself and stay honest.
5. `use-cases/dispatch-containment.yml` launch-window row — already moved by
   the planner (prevented → `unchecked`; spawned-then-contained → surveyed).
   Flip its lifecycle and the two new containment rows' lifecycle to `active`
   only at verification time.
6. Doctrine comments — RecordDurability.swift:50ff, Status.swift:77ff,
   Guardian.swift (FinalStatus.containment) — already rewritten by the
   planner; re-read them after wiring and correct anything the build made
   stale.

- Verify: `\swift test 2>&1 | tail -5` and `uc matrix validate`

### 8. Persistence skew — documented, not tested

An old build reading a record with `containment: clean` refuses the unknown
word (strict decoder). Accepted: the skew window is one machine and one
upgrade, and the failure is loud refusal, not silent misreading. The
arrival-green store guard (`FileSystemDispatchRecordsTests` › `a clean
containment survives the crossing`) pins the current-build round-trip; no
old-build test exists or is owed.

### 9. Acceptance

- `\swift test` — everything green except the 7 untouched placeholders.
- `uc impact` → `uc bind` for the changed rows → `uc verify --row` for:
  `dispatch.containment.every_cli_ending_is_surveyed_and_clean_is_earned`,
  `dispatch.containment.a_containment_verdict_never_rewrites_the_workers_outcome`,
  `dispatch.containment.an_ending_landing_in_the_launch_window_still_contains_the_worker`,
  `dispatch.lifecycle.a_task_the_worker_never_took_is_not_a_success` →
  `uc scan --json`.
- The register, closed out (see the coverage table below).

## Risk → pin map

| Risk | Pin (suite › test, or row/plan line) | State in red set |
|---|---|---|
| R1 wrong-target kill | ContainmentVerifierTests › exact-mark refusal (×3); GuardianRunTests › the survey for one dispatch does not touch its neighbour | red |
| R2 clean-by-stale-list | ContainmentVerifierTests › a marked pid born between scans is never cleared by the stale list | red |
| R3 no-clean pins move deliberately | plan task 7, six named movements | plan |
| R5 verifying races | GuardianVerifyingPhaseTests › stalled-survey terminate; › throwing survey reaps and faults; › survey between killpg and reap | red |
| R6 zombie liveness | ContainmentVerifierTests › an un-reaped leader reads gone; plan task 1 (empirical); GuardianRunTests › plain run (arbiter) | red |
| R7 persistence | FileSystemDispatchRecordsTests › a clean containment survives the crossing; plan task 8 (skew) | arrival-green guard |
| R9 real escapee | GuardianRunTests › an escapee that left the group is found by its mark and removed (with started-witness) | red |
| Happy: plain clean (unit + real) | GuardianVerifyingPhaseTests › stopped/own-exit clean; GuardianRunTests › a plain run earns a clean containment | red |
| Happy: required-action failure → fault | ContainmentVerifierTests › a discovery that cannot scan; GuardianVerifyingPhaseTests › survey-cannot-run | red |
| Happy: unchecked survivors | GuardianVerifyingPhaseTests › prevented launch (guard); AnEndpointAnswerBecomesTheTranscriptJourney:123, OwnerLossEndsCancelledJourney:78 (existing, MUST NOT MOVE) | green guards |
| ADR 022 cl 12 orthogonality | GuardianVerifyingPhaseTests › exit zero beside a survivor; row a_containment_verdict_never_rewrites… | red |
| Delivery (both placeholders + state) | GuardianRunTests › hand-over (×3), › never reports success…, › fails only the dispatch… | red |
| Status/wait rendering of clean | StatusTruthTests › containment is reported as the record holds it (+ `.clean` argument) | arrival-green guard |
