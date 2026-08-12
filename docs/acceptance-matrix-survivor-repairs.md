# The eleven survivors, and what looking harder found

**2026-08-12.** Companion to `acceptance-matrix-trust-audit.md`, which measured
thirty rules broken at the product site and **eleven rows that stayed green with
their own rule broken**. This document is what happened when those eleven were
repaired and the sweep was then widened into the files the first one never
touched.

Everything below was produced by running something in this session, serially, on
one worktree. Nothing is carried over.

---

## 1 · The eleven

All eleven now redden under **the exact mutation from the evidence file**.

```
  planted 11   caught 11   survived 0   inconclusive 0
```

Per-mutation records: `docs/evidence/survivor-repairs-2026-08-12.json`.

| Row | The red that now fires |
|---|---|
| `dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as` | `a protected key a row declared never reaches the worker's environment` |
| `dispatch.observe.what_cowork_has_not_looked_at_says_so` | `a settled ending with no transcript at all still reads complete` |
| `dispatch.verdict.a_killed_worker_never_reads_as_success` | `a signalled ending is failed whatever number it carries` |
| `dispatch.configuration.a_broken_file_is_refused_rather_than_guessed_at` | `a file cowork cannot read stops it serving anything` (3 new spellings) |
| `dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for` | `a declared path wins over the shape's own default` |
| `dispatch.profiles.a_project_asking_for_nothing_receives_nothing` | `an explicit empty selection exposes nothing through the gate a caller reaches` |
| `catalogue.an_endpoints_own_listing_comes_back_whole` | `counts what it rendered when the listing does not fit in one answer` |
| `catalogue.narrowing_narrows_the_contact_and_not_just_the_answer` | `refuses a key it does not declare before contacting anything` |
| `catalogue.the_snapshot_revision_identifies_the_row_it_answered_about` | `changes when a CLI row changes how it takes a model` |
| `capabilities.a_row_never_contradicts_the_configuration_that_is_loaded` | `carries each rejected row's own reason rather than a word invented here` |
| `hands.a_rejected_row_is_not_attempted` | `a configuration-rejected row is not attempted however it is named` |

### The shape they shared

Every one was a test aimed **one layer beside its rule**, and the four ways that
happened are worth more than the eleven fixes:

- **The rule had a second lock nothing reached.** `ChildEnvironment.built`
  filters protected keys a second time, after `Configuration` has already
  refused them at load. Because the first lock refuses the file outright, no
  configuration carrying such a key ever arrives at the second — so the entire
  suite passed with the second filter deleted. The lock exists precisely for a
  route that skips the first, and a test that can only arrive through the first
  can say nothing about it.

- **The fixture never reached the boundary.** `model-count` and the lines under
  it can only disagree past the 32 KB bound. Every arm served three models.

- **The promise had no arm at all.** The narrowing row's fourth outcome — an
  undeclared argument is refused rather than ignored — was simply never tested,
  while outcomes one to three were.

- **The test asserted a rendering while the rule lived in a parser.** The
  provider row's default dialect was pinned by constructing `Provider` directly,
  which reads that type's *own* default argument. The default a written file
  receives is a second, independent one inside the configuration reader. The two
  merely agreed.

### Three rows left the unit suite

`hands.a_rejected_row_is_not_attempted` and
`dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for` are
now verified by journeys against the real binary, and `journeys.tsv` and their
`@use-case` markers moved with them. The providers row's own
`verification_policy` had asked for `evidence_kind: live_demo` with
`required_verifiers: [journey]` all along, while the gate ran a unit suite.

`dispatch.profiles.a_project_asking_for_nothing_receives_nothing` **stays a unit
proof, and that is a fact about the product rather than the test.** Nothing in
`Sources/` ever constructs a `Configuration` with a selection other than
`.absent` — the project-file reading that would set one is an unimplemented gap.
No tool call can reach that state today. The test now drives the public method
the mutation actually gates, with an `.absent` control so it cannot be satisfied
by answering `Set()` to everything, and says all of this in as many words.

### One survivor was not a weak row

**`dispatch.verdict.a_killed_worker_never_reads_as_success` — M20 is an
equivalent mutant.** The mutation narrows the signal rule to *signalled AND
non-zero*, and every ending this product can construct already satisfies that:
`ExitStatus` becomes `.killed(by:)` only when the signal bits are set, and all
three `CompletedRun` construction sites project both halves of the evidence from
that one value. The state the mutation needs is unreachable.

Proved rather than asserted. The **reachable** form of the same defect —
decoding the wait status at the wrong byte, which is the historical bug this
row's own doc comment names — was planted, and the row went **red**:

```
CAUGHT  M20-decode  dispatch.verdict.a_killed_worker_never_reads_as_success
        red: "a worker stopped by a signal is failed, and named as killed"
```

An arm was still added, pinning the rule's shape: being killed outranks the
number beside it, unconditionally. The coincidence that makes the narrowing
harmless is a property of one enum today, not a guarantee. (`VerdictTests.swift`
already contained an assertion that fails under this mutation — it carries no
`@use-case` marker, so the gate never credited it.)

---

## 2 · The widened sweep

Forty-one further rules broken across **27 source files the first sweep never
touched**.

```
  planted 41   caught 9   survived 32
```

Records: `docs/evidence/mutation-sweep-widened-2026-08-12.json`.

### Read this rate correctly

**78% is not comparable with the first sweep's 36.7%, and quoting it as though
it were would be the same error this whole exercise exists to correct.** The
first sweep sampled ordinary rules. This one was deliberately aimed at the
places a survivor was most likely to be hiding — boundary conditions, empty and
duplicate cases, ordering and precedence rules, and branches suspected of having
no test at all.

So the honest sentence is not *"the matrix is 78% hollow."* It is:

> **Where a rule is a boundary, an ordering, or a branch the fixtures never
> reach, this matrix does not hold it — and that is now measured rather than
> suspected.**

An adversary who knew where to aim found a survivor four times out of five.

### Where they are

| Area | Survivors | Files |
|---|---|---|
| `dispatch.workspace` | 7 | `Dispatcher`, `WorkspaceProvisioning`, `WorkspaceTeardown` |
| `dispatch.purge` | 5 | `SealedOutputQuota`, `RecordLock`, `OutputGeneration` |
| `dispatch.output` | 4 | `OutputPages`, `WorkerDeclaration` |
| `dispatch.enumeration` | 4 | `ListFilter`, `Listing` |
| everything else | 12 | 14 files |

**`dispatch.workspace` is the one to look at first**, because its rules are
fences and a fence that is not tested is not a fence. The sharpest:

- **`C01` — a caller-granted path may never BE cowork's own workspace root.**
  The check is `grant == root || grant.hasPrefix(root + "/")`. Deleting the
  exact-match half lets a caller dispatch straight into cowork's root. The only
  test stages one intruder path, a true child, never the root itself.
- **`C04` — the provisioned directory's leaf name cannot contain a separator.**
  No test references a traversal-shaped id at all.
- **`C06` / `C05` — a pre-existing condemnation record must match the one being
  relied on before a delete proceeds.** Replacing the comparison with `true`
  survives; nothing stages a mismatched record.

Four boundary rules in `ListFilter` and `OutputPages` share one shape: the tests
use wildly oversized values — a 1 MB task filter against a 2048-byte bound —
and never the boundary byte itself. **A test that only ever uses inputs
comfortably outside a limit has not tested the limit.**

### Calibration worth keeping

Each candidate carried a prediction, written before anything was run. **The
predictions were right 36 times out of 41**, and 7 of the 9 catches were called
in advance. The five misses are listed in the evidence file; two rules predicted
to survive were caught, which is the harmless direction, and three predicted to
be caught survived.

Reading a test file and asking *"does any fixture here actually reach this
line?"* is a cheap and reasonably accurate proxy for planting the mutation —
worth doing while a test is being written, rather than in a sweep months later.
It is not a substitute: the two rules it wrongly wrote off as untested were both
covered, and the only way to know was to run them.

---

## 3 · How this was measured

`scripts/mutate.py`, serially, one plant in the tree at a time.

**A red is credited only when the run NAMES a failing test.** Under parallel
load this suite has descheduled a test process for six to fourteen seconds, and
a starvation failure is indistinguishable from a caught mutation by exit code
alone — the direction that manufactures a **false CAUGHT** and reports the gate
as honest when it is not. A red run with no named failing test is
`INCONCLUSIVE` and never counted as a catch. Across all 52 mutations here:
**0 inconclusive**.

The verifier is resolved from `journeys.tsv` at run time, not from the sweep
record, so a row whose verifier is upgraded from a unit suite to a journey is
measured against the suite the gate would actually run.

Every mutation: green control before, green control after, `git checkout` of the
one file, `git status --porcelain -- Sources/` clean afterwards, canary
`/tmp/cowork-must-not-exist` asserted absent on both sides.

### The suites, after all of it

```
  CoworkTests      762 tests in 205 suites    0 issues
  CoworkKitTests   713 tests in  81 suites    1 issue
```

The one issue is the deliberate `unimplemented()` — *keeps a dispatch alive
after its caller exits* — which stays.

### A note on who did the work

The cheap worker pool this was meant to fan out across was unavailable: the
qwen-cloud quota is exhausted until 08-19, reported by the endpoint itself as
`endpoint.http=429 … insufficient_quota`. Worth recording separately is *how*
it was unavailable — the `opencode/qwen` CLI row **hung silently for thirty
minutes** on a trivial task, while the `qwen-sub` endpoint row returned the
quota error in 150 seconds. The failure was legible on one path and invisible on
the other.

Candidate generation was substituted onto native subagents. The measuring was
serial and was not delegated.

---

## 4 · What a user can now trust that they could not

- **The eleven rows are worth their status.** Each was re-planted with the exact
  mutation that defeated it and each went red, naming a specific new assertion.
- **`capabilities`, `catalogue` and `hands` are no longer a total blind spot.**
  That area was five mutations, five survivors. All five now bite, and two of
  the three rows verified by a unit suite were upgraded to journeys against the
  real binary.
- **A killed worker reading as success is genuinely defended** — proved by
  planting the reachable form of the defect, not assumed from the equivalent
  mutant's survival.

Still not to be trusted:

- **`dispatch.workspace`'s fences.** Seven survivors, including a grant check
  that admits cowork's own root. These are the next thing to fix and they are
  security-shaped.
- **Any boundary in this codebase.** Every boundary mutation planted survived.
  The rule is general: fixtures sit comfortably inside limits, so the limits
  themselves are unproved.
- **`dispatch.profiles`** end to end, until project-file reading exists.
- The count as a coverage claim, for the reason the first audit gave.

**The single most useful next action** is `dispatch.workspace`: seven survivors
in three files, all of them fences, and one of them says a caller may be handed
cowork's own root.

---

**Done, later the same day.** All seven now redden under their exact mutation,
and fifteen further rules around grants, provisioning and reclaim were planted
behind them (4 caught, 11 survived, 0 inconclusive). The account, the shapes the
seven shared, and what is still not to be trusted:
`acceptance-matrix-workspace-fences.md`.
