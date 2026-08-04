# The loop — the process that worked, written down

Distilled from the overnight run of 2026-08-04, which landed five milestones and
then caught two orphan bugs that no unit test could see. Every gate below exists
because something got through without it.

Companion to `work-disciplines.md`. That file is the general contract; this is
the cowork-specific cycle that satisfies it.

---

## Before the cycle — the plan is judged, once, up to five rounds

```
╭─ ONCE PER PLAN · BEFORE ANY CODE ─────────────────────────────────────────────╮
│                                                                                │
│    ┌──── PLAN ◄─── revise ◄─── findings ◄─── ALBUS, JUDGING ADVERSARIALLY      │
│    │                                          army_fresh(role: "adversary")    │
│    └──────────────────────────────────────►   then army_follow_up — ONE chat,  │
│                     upload the file                so it accumulates the       │
│                 (context[].path — Albus            argument instead of         │
│                  cannot see your disk;             re-hearing it each round    │
│                  a path in prose is just text)                                 │
│                                                                                │
│    STOP on WHICHEVER COMES FIRST:                                              │
│      ◆ a round returns no genuine change ....... the real signal. stop early.  │
│      ◆ five rounds are spent ................... the hard ceiling. build.      │
│                                                                                │
│    Save every round to docs/superpowers/reviews/YYYY-MM-DD-<topic>.md.         │
│    A finding you decline is recorded WITH the reason — a declined finding      │
│    that later comes true and was never written down is the expensive kind.     │
│                                                                                │
│    ── what this cost and bought, 2026-08-04 ─────────────────────────────────  │
│       v1 · 8 milestones ............ 15 findings, 10 High                      │
│       v2 · 9 milestones ............ 12 findings,  9 High                      │
│       v3 · 4 milestones, "atomic" ... 9 findings,  8 High                      │
│       v4 · 5, dark-then-activate .... 7 findings — NO-BUILD, one blocker       │
│       v5 · ......................... build                                     │
│                                                                                │
│    THE DECOMPOSITION WAS THE DEFECT THREE ROUNDS RUNNING. No amount of         │
│    careful implementation would have found that. "No-build as specified,       │
│    and here is the single first change" is the most useful answer a review     │
│    can give — treat it as a gift, not a setback.                               │
╰────────────────────────────────────────────────────────────────────────────────╯
```

**Scope.** Judge the plan, not each iteration — five rounds *per plan*, not per
commit. A plan with no architecture in it (a bugfix, a rename) does not need a
round at all; say so and go. Anything that draws a new boundary, moves a
responsibility, or decides an ordering gets judged before a line is written.

## The cycle

```
╔═══════════════════════════════════════════════════════════════════════════════╗
║  BASELINE RAIL — carried into every step, re-checked at every gate            ║
║  499 tests · 485 passing · 14 failing  (the unimplemented() placeholders)     ║
║  THE 14 NEVER MOVE. A change in the count is a decision that moved by         ║
║  accident — stop and find it. Never adjust the test to restore the number.    ║
╚═══════════════════════════════════════════════════════════════════════════════╝

  0 ┃ WAKE
    ┃   Read the HANDOFF first, then the plan.
    ┃   The plan says what was intended. The handoff says what is true.
    ┃   Its "what to check first" list is the queue.
    ▼
  1 ┃ FRAME
    ┃   One deliverable. Name it in the user's words.
    ┃   architecture? design with the user, visually, before any code.
    ▼
  2 ┃ SPEC — AND THE ROW IS PART OF IT     ◆ USE-CASES, AND THIS IS THE PLACE
    ┃
    ┃   ★ THE ROW SAYS WHAT TO BUILD. Write or update it HERE, in the red
    ┃     phase, beside the failing test — NOT at the end. A row written
    ┃     afterwards is a description of what you happened to build; a row
    ┃     written first is the thing you are building TO.
    ┃
    ┃   ├─ uc matrix list ....... which rows does this touch?
    ┃   ├─ no row? ............... WRITE IT. it is the specification.
    ┃   ├─ a row that now lies? .. FIX IT BEFORE THE CODE, so the correction
    ┃   │                          is a decision and not a tidy-up
    ┃   └─ uc bind ............... to the test that will prove it
    ┃
    ┃   ★ I WRITE THE TESTS. Never a subagent. They must drive a REAL
    ┃     worker end to end — a unit test cannot see a wire that is not
    ┃     there, and a delegated test once passed against the very bug it
    ┃     was written to catch.
    ▼
  3 ┃ RED
    ┃   Run them. They MUST fail, and the failure text must name the
    ┃   actual defect. No red, no spec — you have written a tautology.
    ▼
  4 ┃ BUILD
    ┃   Opus subagent implements against my tests. The brief carries:
    ┃   the spec file · the invariant it must not break · the baseline
    ┃   counts · "report every decision I did not specify".
    ▼
  5 ┃ READ                                     ┌──────────────────────────────┐
    ┃   I read every changed file myself.      │ WHY: BOTH bugs that survived │
    ┃   A summary is not evidence.             │ activation were named in a   │
    ┃   Read the subagent's report closely —   │ subagent's own report, which │
    ┃   its hedges are the map.                │ flagged and declined them.   │
    ▼                                          └──────────────────────────────┘
  6 ┃ VERIFY                                       ◆ USE-CASES, CONFIRM ONLY
    ┃   Xcode MCP RunAllTests. I read the counts. Never the command line,
    ┃   never a subagent's claim that tests pass.
    ┃   ├─ baseline moved? ............ STOP. Investigate. Do not adjust.
    ┃   ├─ subagent pushed back? ...... TAKE IT SERIOUSLY. Mine was wrong once.
    ┃   └─ uc verify --row → uc scan --json
    ┃      Confirming a row written at station 2, NOT writing one now.
    ┃      If you are discovering rows here, you built without a spec.
    ▼
  7 ┃ PROVE
    ┃   The real binary, over stdio, driving a real worker.
    ┃   Green tests are a signal. THIS is the gate.
    ▼
  8 ┃ COMMIT
    ┃   One logical step. The message says WHY and names the failure
    ┃   prevented — not what the code does. No pushes.
    ▼
  9 ┃ RECORD
    ┃   Update the handoff: what is done, what is knowingly NOT done,
    ┃   what to check first. A handoff wrong about its own repo is
    ┃   worse than none.
    ▼
    ├──────► back to 0 ── while deliverables remain in this plan
    ▼
 10 ┃ SIGN-OFF GATE              ◆ USE-CASES, FULL RUN, SUBAGENT, ≤5 ROUNDS
    ┃   ★ NOTHING IS SHOWN TO THE USER AS DONE UNTIL THIS HAS RUN.
    ┃   Dispatch use-cases:use-cases-demo over the WHOLE deliverable —
    ┃   a real showcase against .build/release/cowork, not a walkthrough.
    ┃   ├─ uc scan --json ......... must exit 0, 0 invalid, 0 policy_blocked
    ┃   ├─ uc matrix validate ..... must stay ok
    ┃   └─ every touched row ...... VERIFIED_LOCAL, or NAMED as unproven
    ┃                               with the reason. Never a silent gap.
    ┃
    ┃   ┌─ AND RUN IT AGAIN ─────────────────────────────────────────────┐
    ┃   │ One sweep does not see everything. Each round starts from the  │
    ┃   │ last round's findings and asks what it did NOT cover — a       │
    ┃   │ modality not driven, a claim not verified, a row waved past.   │
    ┃   │                                                                 │
    ┃   │ STOP on whichever comes first:                                  │
    ┃   │   ◆ a round surfaces nothing new ..... the real signal          │
    ┃   │   ◆ five rounds are spent ............ the hard ceiling         │
    ┃   │                                                                 │
    ┃   │ Same shape as station 0, and for the same reason: the thing     │
    ┃   │ you are looking for is the thing the last pass could not see.   │
    ┃   └─────────────────────────────────────────────────────────────────┘
    ▼
    └──► hand to the user with the evidence ─ COMPLETE, BLOCKED or NEEDS INPUT

  ⚠ ANY red signal at any station: stop and surface it with the evidence.
    Never mutate an input or an expectation to make the light go green.

  ⚠ THE USER SIGNS OFF. Station 10 produces the evidence for that decision
    and never the decision itself. A generated plan, walkthrough or capsule
    is prepared material — only a performed run is a demo.
```

### Red is not one thing — sort it into four, always

A gate that reports "12 red" has told you nothing and will be ignored by the
third run. Every red row is exactly one of these, and the sorting is the
deliverable:

| | Category | What it means | What to do |
|---|---|---|---|
| 1 | **PASSES** | performed, evidence recorded | nothing |
| 2 | **Red: not built yet** | the behaviour genuinely does not exist | **fine.** Say so plainly and move on |
| 3 | **Red: harness missing** | the behaviour works; the verifier cannot see it | fix the harness, not the code |
| 4 | **Red: actually broken** | claimed to work, does not | **this is what the gate exists for** |

Categories 2 and 3 are the ones that get conflated, and conflating them is how
a real gap hides behind "oh, that's just the stub". Category 4 is reported
loudly, with the reproduction, before anything else is said.

### Station 10 is currently unpassable, and that is the finding

`use-cases/verifiers/run.sh` is a deliberate always-fail stub, so every bound
row records a FAILING verification and reads `STALE_LOCAL`. **Until it is
replaced with a harness that drives `.build/release/cowork`, this gate cannot
go green for anything.**

That does not make the gate ornamental — it makes it the thing that keeps
saying so. Its honest output today is *"here is precisely what is unproven, and
why"*, handed over alongside the work rather than instead of it. Replacing the
stub is therefore not housekeeping; it is what converts every future run of
station 10 from a report into a gate.

### The two use-cases roles are not the same agent

| Station | Agent | Job |
|---|---|---|
| 1 · FRAME | *(inline)* | `uc matrix list` — name the rows, or write the missing one, as acceptance criteria |
| 6 · VERIFY | `use-cases:use-cases-updater` | keep bindings current with the code as each deliverable lands |
| 10 · SIGN-OFF | `use-cases:use-cases-demo` | perform a real run over the whole deliverable and record the evidence |

Using the updater at station 10 would keep the matrix tidy and prove nothing.
Using the demo agent at station 6 would stage a showcase for a deliverable that
is not finished. They are different jobs.

## The seven rules that did the work

| | Rule | The failure it prevents |
|---|---|---|
| 0 | **Albus judges the plan before code, ≤5 rounds** | Building the wrong decomposition beautifully |
| 1 | **The baseline never moves** | A decision changing by accident, invisibly, under a green suite |
| 2 | **I write the tests, subagents implement** | A test written by the same reasoning that wrote the bug |
| 3 | **Every milestone proven by a real worker** | Components each individually proven, wired to nothing |
| 4 | **I verify, and read the counts myself** | Accepting "tests pass" as a fact when it is a claim |
| 5 | **the row is written in the RED phase, with the test** | Acceptance becoming a description of what you built |
| 6 | **Nothing is shown as done before station 10** | Handing over work whose acceptance nobody performed |

Rules 0 and 3 are the two ends of one idea: **the expensive mistakes are not in
the code.** One is made before writing it, the other between the pieces of it,
and a passing suite sees neither. Rule 6 is what stops the third kind — the
mistake of calling something finished because it compiled and you were tired.

## What last night got wrong, so this cycle exists

- **use-cases was done at the end**, as a scramble, and turned out to have an
  always-fail verifier stub behind it. Worse, it happened AGAIN on 2026-08-04
  even with this document open: tests written, code shipped, updater run
  afterwards. That is why station 2 now carries the row explicitly and station 6
  is confirm-only. A row written after the code cannot fail — it was authored
  by looking at what the code does, which is the definition of not being a
  specification.
- **The plan had no rule that a milestone must be proven end to end.** Two bugs
  walked through activation because of it. Station 7 is that rule.
- **The review rounds were nearly cut short at three.** The ceiling was raised
  to five mid-run and rounds four and five produced the no-build verdict and
  the blocker that reshaped the whole plan. Five is the ceiling for a reason;
  three would have shipped the wrong shape.
