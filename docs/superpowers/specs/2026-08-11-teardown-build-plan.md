# The teardown build plan — opt-in, declaration-gated, and the reclaim never re-litigated

2026-08-11 · branch `containment` · worktree `/Users/adamcarter/repos/cowork-v2-containment`

The red set is committed: rows, skeletons, and failing tests. This plan orders
the build. Every task names its red test(s), the files it touches, and the
command that proves it. **Scope**: ADR 027 clauses 3, 4, 5, 8, 9 — the caller's
declared teardown, run behind the gates. **Ruled, do not re-decide**:

- **Opt-in.** No `teardown` declared means NO teardown, ever. The directory is
  kept and follow-up-able; accumulation is the caller's stated choice.
- **One object.** The dispatch key is `teardown: {command: [...], on: [...]?}`.
  An endings list without a command is unrepresentable, not refused (the
  workspace-union precedent). `on` defaults to `{succeeded}`, is widen-only,
  and names only the six ADR 018 terminal states, each once.
- **The reclaim protocol is SHIPPED and adversarially reviewed**
  (`WorkspaceRoot.reclaim`: quarantine → verify identity → condemn on fsynced
  record → descriptor-relative delete). This feature gates and orchestrates IN
  FRONT of it. No task below may change it, and no test demands that.
- **Crash = no resume**, not even reclaim-only: a follow-up may legitimately
  occupy the directory after a restart, and re-running a caller argv is
  non-idempotent. The decision is re-derivable from the record; status says
  decided-not-run (the derived hold).
- **R7 accepted, stated, untested**: an old build reading a v6 record skews
  toward a silent leak (fields dropped, teardown never runs), never toward a
  wrong delete. No test is owed.

Baseline before this slice: CoworkKitTests 573 tests / 69 suites with EXACTLY
7 deliberate `unimplemented()` issues (6 DispatcherTests + 1 VerdictTests —
they do not move); Journeys 710 tests / 195 suites green. After the red set,
measured 2026-08-11: CoworkKitTests 615/75 (42 new: 26 red tests, 16
arrival-green guards), Journeys 714/196 (4 new: 3 red, 1 guard), placeholders
untouched at exactly 7. Target after this plan: everything green except the 7
placeholders. (Known load flakes, each re-run green in isolation and none of
them this slice's: the `nc`-stub journeys TheGrammarIsAnOrderedPipeline and
TheValueIsReadAtTheLastResponsibleMoment, and GuardianRunTests' three
wall-clock `< 5s` bounds, which the red set's real sleeps and hooks push past
under full-suite parallelism. Do not chase them through this plan.)

## The skeletons already in place (do not re-decide these)

- `Sources/CoworkKit/WorkspaceTeardown.swift` — `TeardownDeclaration` (argv +
  endings, `defaultEndings = [.succeeded]`), `TeardownRequest` (the unjudged
  caller shape: `command` + raw `on` strings, raw so refusals can carry the
  exact offending word), `TeardownFact` (two-stage: `Hook` exit /
  deadlineExpired / bounded diagnostics; `Reclaim` with the NEUTRAL
  `already_absent`), and `TeardownRunner` — inert on purpose: `tearDown`
  returns an empty fact, `sweepNeverSpawned` returns `[]`. The deadline
  (`hookDeadline = 60s`) and output bound (`hookOutputBytes = 4096`) are named
  constants; the deadline is injectable for tests only.
- `DispatchRecord` — birth-frozen `provisioned` + `teardown`; mutable
  `everSpawned` (NOT yet set by `spawned()` — that is task 2) and
  `teardownFact` via `notingTeardown` (the `capturing` pattern: structurally
  cannot touch verdict/containment/settlement) and `carrying(everSpawned:teardownFact:)`
  for the decoder.
- `DispatchRecords.noteTeardown(_:_:owner:)` — protocol requirement with a
  `notCommitted` default; the real stores override it in task 2.
- `Dispatcher.Failure.Refusal` — the eleven new named cases with messages;
  `dispatch(... teardown: TeardownRequest? = nil)` accepts and ignores (the
  gate is task 1).
- `Registry.init(... teardown: TeardownRunner? = nil)` — held, never consulted
  (the trigger is task 5). `nil` is teardown off; no filesystem authority by
  construction.
- `WorkspaceRoot.location` — the root's name, for the R2 refusal only.

## Ordered tasks

### 1. The declaration gate in the Dispatcher

Judge `TeardownRequest` at the top of `dispatch()`, with the other
argument-shape refusals — BEFORE the workspace is resolved, before anything is
provisioned, recorded or spawned. Order pinned by the tests: the
provisioned-workspace rule first (both keys' presence requires
`workspace == .provisioned`), then command shape (non-empty, absolute first
element, no NUL anywhere in command or `on`, no element that contains
`{workspace}` without being it), then the `on` vocabulary (known terminal
names only, no duplicates, must contain `succeeded`). A validated request
becomes a `TeardownDeclaration` (default endings when `on` is nil).

- Red: `WorkspaceTeardownDeclarationTests` › the 17-case matrix, › declaration
  without a provisioned workspace
- Guard: › a well-formed declaration dispatches
- Files: `Sources/CoworkKit/Dispatcher.swift`
- Verify: `\swift test --filter WorkspaceTeardownDeclarationTests 2>&1 | tail -20`

### 2. Record it: birth-frozen fields, `everSpawned`, store v6, `noteTeardown`

- Dispatch path: the record is born with `provisioned: true` exactly when the
  union case was `.provisioned`, and `teardown:` the validated declaration
  (only there — follow_up inherits a workspace, never a teardown).
- `DispatchRecord.spawned()` sets `everSpawned = true` — the same install
  `registerSpawn` already pays for, zero extra IO (R3's first half).
- `FileSystemDispatchRecords.Stored`: flat fields on the file's own habit —
  `provisioned`, `everSpawned`, `teardownArgv`, `teardownEndings` (raw-value
  strings), `teardownHookExit`, `teardownHookDeadlineExpired`,
  `teardownHookDiagnostics`, `teardownReclaim`. All `decodeIfPresent` with the
  truthful defaults (false / nil). **`currentVersion` moves to 6 in the same
  commit that adds the fields** — the route-absence damage rule at
  `FileSystemDispatchRecords.swift:1175` uses `>=`, so it keeps working
  unchanged; nothing pins 5 (searched).
- `noteTeardown` on both real stores, on the `settleCapture` pattern verbatim:
  `exclusively(id) { read; install(existing.notingTeardown(fact).owned(by:)) }`.
  A terminal record is exactly what it is for.

- Red: all of `WorkspaceTeardownRecordingTests` except the guard
- Guards: › a record from before teardown existed reads as undeclared;
  `TheRecordKeepsTheRouteAndNeverResplitsTheNameTests` (its legacy fixtures
  filter to pre-slice keys — correct, do not touch);
  `FileSystemDispatchRecordsTests` whole suite
- Files: `Sources/CoworkKit/Dispatcher.swift`, `DispatchRecord.swift`,
  `FileSystemDispatchRecords.swift`, `InMemoryDispatchRecords.swift`
- Verify: `\swift test --filter "WorkspaceTeardownRecordingTests|FileSystemDispatchRecordsTests|TheRecordKeepsTheRoute" 2>&1 | tail -20`

### 3. R2: a caller grant may not resolve under cowork's root

In `dispatch()`, when the union case is `.granted` and a `workspaceRoot` is
held: canonicalise both (`standardizedFileURL` + `resolvingSymlinksInPath`,
the same normalisation `WorkspaceRoot.init` applies) and refuse
`grantUnderCoworkRoot` when the grant's path is the root or beneath it.
Before `workspaces.resolve` — the refusal is about the NAME'S place, and
opening the directory first would be the side effect the gate exists ahead of.

- Red: `WorkspaceTeardownDeclarationTests` › a caller grant under cowork's
  workspace root is refused by name
- Files: `Sources/CoworkKit/Dispatcher.swift`
- Verify: `\swift test --filter WorkspaceTeardownDeclarationTests 2>&1 | tail -20`

### 4. `TeardownRunner.tearDown`: hook, then reclaim, fact either way

- Build the hook invocation: the record's frozen argv, `{workspace}`
  substituted whole-element only with the record's workspace path (the
  `Invocation.workspaceToken` rule — never `replacingOccurrences`, which is
  the `:158` substring trap this grammar exists to avoid).
- Spawn through the injected `ProcessControl` seam: `workspace: nil` (the
  child starts in cowork's own directory — NOT the doomed one), environment
  `ChildEnvironment.built(declaring: [:])` (allow-list + reviewed PATH, no
  credential keys, no dispatch mark — the dispatch is settled and the hook is
  not its worker), own group / CLOEXEC / clean signals for free from the seam.
- Deadline: wait for exit with the runner's bound; on expiry
  `signalGroup(SIGKILL)`, reap, record `deadlineExpired: true, exit: nil`.
- Capture both channels into one bounded diagnostics string
  (`hookOutputBytes`); drop the excess, never block on it.
- Stage two: if the workspace path no longer exists → `already_absent`
  (NEUTRAL — `git worktree remove` ending well). Otherwise
  `WorkspaceRoot.reclaim(ProvisionedWorkspace(id: record.id, path:,
  identity: record.workspace.identity))`, mapping `Reclamation` onto
  `TeardownFact.Reclaim`. A non-zero or killed hook NEVER stops the reclaim.

- Red: all six of `WorkspaceTeardownRunnerTests`
- Files: `Sources/CoworkKit/WorkspaceTeardown.swift`
- Verify: `\swift test --filter WorkspaceTeardownRunnerTests 2>&1 | tail -20`

### 5. The trigger: only a COMMITTED settle, tracked, drained

In `Registry.settleEvidence`, at the point where `records.settleEvidence`
has answered — and ONLY on `.committed`:

```
gate:  runner != nil
       record.provisioned && record.teardown != nil
       record.state ∈ record.teardown.endings
       containment == .clean            (fault AND unchecked both suppress)
durability == .committed                (installedButNotFlushed suppresses)
```

NOT behind the `settlement == .pending` guard at ~line 1030 — that guard
passes on live interactive records, and a completed TURN must never trigger
teardown. The trigger reads the durability of the install it just made.

Spawn a TRACKED `Task` (a set on the actor): `runner.tearDown(record)`, then
`records.noteTeardown` with the fact (best effort, like `noteStanding`'s
cleanup — but a failed write is a settlement-style fault worth a stderr line,
not silence). `shutdown()` awaits the tracked set AFTER the drain group
completes, so `main` exits only once every fact is written and every reclaim
has run. Teardown during the drain (a widened `cancelled`) is correct and
intended — the drain claims, settles, and the settle triggers.

- Red: `WorkspaceTeardownGateTests` › golden hook-then-reclaim, › widened set
  (×2, one of them `cancelled`), › shutdown exits only after the fact (R6)
- Guards that must stay green: › ending outside the set (×5), › containment
  not clean (×2), › undeclared never torn down, › evidence not committed,
  › settlement fault
- Files: `Sources/CoworkKit/Registry.swift`
- Verify: `\swift test --filter WorkspaceTeardownGateTests 2>&1 | tail -20`

### 6. R1: `follow_up` refuses a torn-down predecessor

In `followUp`, after the terminal/blocked checks and BEFORE any handle or
backend check (the red test proves precedence by staging no handle):
`record.provisioned && record.teardown != nil && record.state ∈
record.teardown.endings` → `predecessorTornDown`. All three facts are birth-
or terminal-frozen — no race with the reclaim, no filesystem consulted.

- Red: `WorkspaceTeardownDeclarationTests` › follow_up is refused by name
  after a torn-down predecessor
- Guards: › an ending outside the set leaves the predecessor followable,
  › an undeclared predecessor is never refused as torn down
- Files: `Sources/CoworkKit/Dispatcher.swift`
- Verify: `\swift test --filter WorkspaceTeardownDeclarationTests 2>&1 | tail -20`

### 7. R3: the never-spawned startup pass

`TeardownRunner.sweepNeverSpawned(records:)`: enumerate `identifiers()`, read
each record, and for one that is `provisioned && !everSpawned` whose ROOT-LEVEL
directory exists (check first — a name something else may hold by now is not
re-rolled), rebuild `ProvisionedWorkspace` from the record's workspace
path/identity and call the existing public `rollback()`. Provision records are
never unlinked, so the identity check inside rollback still has its authority.
A record that is not provisioned, or that ever spawned, or that has no
directory, is passed over. NOTE for the builder: startup ownership
reconciliation may have already ended a crashed `launching` record `cancelled`
— `everSpawned == false` is still the proof that matters, terminal or not.

Wire it in `main.swift`'s startup housekeeping task, beside
`workspaceRoot.sweep()`.

- Red: `NeverSpawnedSweepTests` › a never-spawned provisioned directory is
  rolled back at startup
- Guards: the four other `NeverSpawnedSweepTests` tests;
  `APreSpawnRefusalLeavesNoDirectoryJourney` › startup sweeps only workspace
  trees its durable records justify (the undetached, record-less tree at line
  136 MUST still survive)
- Files: `Sources/CoworkKit/WorkspaceTeardown.swift`, `Sources/Cowork/main.swift`
- Verify: `\swift test --filter "NeverSpawnedSweepTests|APreSpawnRefusal" 2>&1 | tail -20`

### 8. Rendering: the fact, the derived hold, the bounded word

- Status (`Status.swift` / `DispatchStatus`): for a record with a fact —
  `teardown-hook-exit: N` (only when an exit exists), `teardown-hook:
  deadline-expired` (only when it did), `teardown-reclaim: <raw value>`.
  For a provisioned + declared + TERMINAL record with NO fact, derive the hold
  and render `teardown-held-by:` exactly one of `containment_fault`,
  `containment_unchecked`, `ending_not_in_set` (fold `evidence_pending` out —
  near-unobservable, ruled). A declared, terminal record with no fact and NO
  hold is the crash window, and renders `teardown: decided-not-run` — the
  crash rule made visible: decided, not run, and never resumed. A fact and a
  hold are mutually exclusive by construction. EVERY line is conditional on
  the dispatch having declared — an undeclared record renders byte-identical
  to today.
- Listing (`Listing.swift`): one renderer-owned word, `teardown: reclaimed`
  (a fact whose reclaim removed or found already-absent) or `teardown: held`
  (declared, terminal, no fact), appended only for declared records — the
  exact-grammar pin (`EscapedListRenderingTests:217`) covers undeclared
  records and must not move.

- Red: all of `WorkspaceTeardownRenderingTests` except the two guards
- Guards: › an undeclared dispatch carries no teardown lines anywhere, › a run
  that happened is never also reported held; `EscapedListRenderingTests`,
  `StatusTruthTests`, `DisplayKeysAreStructuralJourney` (all unmoved)
- Files: `Sources/CoworkKit/Status.swift`, `Sources/CoworkKit/Listing.swift`
- Verify: `\swift test --filter "WorkspaceTeardownRenderingTests|EscapedListRenderingTests|StatusTruthTests" 2>&1 | tail -20`

### 9. The MCP surface: schema, declared keys, parse

- Schema (`main.swift` ~231): `teardown` as an object —
  `command`: array of strings (required), `on`: array with the six-state enum
  (optional), `additionalProperties: false`, `required: ["command"]`.
- Declared-keys set (~744) gains `"teardown"`. `follow_up`'s set does NOT —
  the stray-key gate already refuses it there (journey guard pins it).
- Parse: an object with a `command` array of strings → `TeardownRequest`;
  a missing `command`, a non-array, a non-string element, a non-object
  `teardown` → a transport refusal naming the shape, the way `workspace` and
  `acknowledge_changed_backend` are refused. Everything semantic stays in the
  dispatcher's gate, where CoworkKit tests reach it.

- Deliberate movement (the ONE test that moves, in this same commit):
  `Tests/CoworkTests/DispatchToolTests.swift` › `both tools appear with
  declared schemas` (~153) — the dispatch properties list gains `teardown`,
  with its object shape pinned the way `workspace`'s branches are.
- Red: `ADeclaredTeardownReclaimsTheDirectoryJourney` › a teardown object
  without its command is refused naming the missing half; the other two red
  journeys begin to progress here
- Files: `Sources/Cowork/main.swift`, `Tests/CoworkTests/DispatchToolTests.swift`
- Verify: `\swift test --filter "DispatchToolTests|ADeclaredTeardownReclaims" 2>&1 | tail -20`

### 10. The composition root (R10)

`main.swift` ~171: build `TeardownRunner(control: RealProcessControl(),
root: workspaceRoot)` and pass it to `Registry(... teardown:)`. The default
deadline, never the injectable one. This is the wiring the journey exists to
pin — every unit suite can be green with the binary running teardown for
nobody.

- Red → green: `ADeclaredTeardownReclaimsTheDirectoryJourney` › a succeeded
  dispatch's declared teardown runs and the directory is gone (golden, R10),
  › a completed turn keeps the directory and only the committed settle
  releases it (R5)
- Guard: › follow_up refuses the teardown key as one it does not declare
- Files: `Sources/Cowork/main.swift`
- Verify: `\swift test --filter ADeclaredTeardownReclaimsTheDirectoryJourney 2>&1 | tail -20`

### 11. Acceptance

- `\swift test` — everything green except the 7 untouched placeholders
  (6 DispatcherTests + 1 VerdictTests).
- `uc impact --base 0623768` (the pre-slice base) already names the active
  rows the skeleton edits touched — `dispatch.start.identifier_returns…`
  (span-hit in Dispatcher.swift) and the four Registry-bound lifecycle/observe
  rows — re-verify those alongside the new ones.
- `uc impact` → `uc bind` for the five rows → `uc verify --row` for:
  `dispatch.workspace.teardown_after_a_run_waits_for_containment_and_says_so`,
  `dispatch.workspace.teardown_uses_the_recorded_terminal_state_policy`,
  `dispatch.workspace.unresolved_evidence_holds_the_directory`,
  `dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded`,
  `dispatch.workspace.reclaiming_detaches_before_it_deletes` →
  `uc scan --json`. Lifecycles flip planned → active HERE, not before.
- The register, closed out (table below).

## The deliberate movements — what moves, and what must not

Moved already, by the planner (commit `acef9ef`):

1. `use-cases/dispatch-workspace.yml` header — "teardown does not ship in this
   slice" became the opt-in ruling, the gates, the crash rule and R7.
2. Row `teardown_after_a_run_waits_for_containment_and_says_so` — restaged:
   its premise was pre-containment `unchecked` on a happy path; it now stages
   a survey fault and an owner-loss `unchecked`, with the derived hold named.
3. Rows 393 / 432 / 471 — the object shape, the widen-only set rules, the
   committed-settle trigger, the two-stage fact and the refusal matrix.
4. Row `reclaiming_detaches_before_it_deletes` — rerouted through the product
   teardown path, which is its journey now.

Moves with the build (one, in task 9's commit):

5. `DispatchToolTests` › `both tools appear with declared schemas` — the
   dispatch properties list gains `teardown`.

Must NOT move — the no-teardown world's guards, all currently green:

- `CoworkChoosesTheProvisionedLocationJourney` › two provisioned dispatches
  receive distinct fresh directories — UNDECLARED dispatches retain their
  directories (lines 166–171). Opt-in makes this permanently true.
- `DispatchToolTests` › provisioned requests provisioning… (~475) — same.
- `APreSpawnRefusalLeavesNoDirectoryJourney` › startup sweeps only workspace
  trees its durable records justify — the undetached tree with NO dispatch
  record survives the new pass (line 136).
- `EscapedListRenderingTests` › renders the display grammar and none of the
  old keys (~217) — the exact v5 row grammar for undeclared records; the
  teardown word is conditional, so this does not move.
- `DisplayKeysAreStructuralJourney`, `StatusTruthTests` — same conditionality.
- `DispatchToolTests` › the deleted provision key is refused as stray (~437),
  › a dispatch argument nobody declared is refused (~230) — the stray-key gate
  itself; `teardown` joining the declared set does not touch these arguments.
- The 7 `unimplemented()` placeholders — untouched at exactly 7.

## Risk → pin map

| Risk | Pin (suite › test, or row/plan line) | State in red set |
|---|---|---|
| Declaration gate bypass (any malformed shape reaches a side effect) | WorkspaceTeardownDeclarationTests › matrix (×17) + workspace rule (×2) | red |
| R1 follow-up into a reclaimed directory | WorkspaceTeardownDeclarationTests › follow_up refused after torn-down predecessor; two non-overreach guards | red + guards |
| R2 caller grant under cowork's root | WorkspaceTeardownDeclarationTests › grant under root refused | red |
| R3 never-spawned strand at the root | NeverSpawnedSweepTests › rolled back at startup; WorkspaceTeardownRecordingTests › spawn recorded in the spawned install; 4 guards (spawned / recordless / lookalike / already-gone) | red + guards |
| R5 a turn is not a settle | ADeclaredTeardownReclaimsTheDirectoryJourney › completed turn keeps the directory; plan task 5 (trigger placement) | red |
| R6 facts lost at shutdown | WorkspaceTeardownGateTests › shutdown exits only after the fact; › widened cancelled | red |
| R7 old-build skew | Stated in the row-file header and above: silent leak, never a wrong delete. No test owed | stated |
| R10 wiring theatre (unit-green, binary-inert) | ADeclaredTeardownReclaimsTheDirectoryJourney › golden real-binary path | red |
| Wrong delete via gates (ending/containment/evidence) | WorkspaceTeardownGateTests › kept endings (×5), › containment not clean (×2), › evidence not committed, › settlement fault | arrival-green guards |
| Opt-out erosion | WorkspaceTeardownGateTests › undeclared never torn down; the three must-not-move journey/unit guards above | guards |
| Hook obeyed instead of recorded (ADR 027 cl 8) | WorkspaceTeardownRunnerTests › non-zero recorded + reclaim proceeds, › deadline kill, › bounded output; WorkspaceTeardownRecordingTests › noteTeardown touches nothing else | red |
| Failure story for a directory the hook removed | WorkspaceTeardownRunnerTests › already-removed neutral; WorkspaceTeardownRenderingTests › already-gone reads neutrally | red |
| Hook cwd/env leak | WorkspaceTeardownRunnerTests › cowork's directory, constructed environment | red |
| Substring substitution trap (Invocation:158) | WorkspaceTeardownRunnerTests › whole-element token; declaration matrix › entangled element (×3) | red |
| Suppression invisible (disk-space mystery) | WorkspaceTeardownRenderingTests › held-by containment (×2), › ending_not_in_set; › fact-and-hold exclusive (guard) | red + guard |
| Crash window invisible (no-resume rule unstated) | WorkspaceTeardownRenderingTests › gates released but nothing ran reads decided-not-run | red |
| A representable half-declaration (object missing `command`) | ADeclaredTeardownReclaimsTheDirectoryJourney › teardown object without its command is refused naming the missing half | red |
| Policy drift after restart | WorkspaceTeardownRecordingTests › round-trips the store across a restart | red |
