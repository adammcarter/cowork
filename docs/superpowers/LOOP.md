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
║  485 tests · 470 passing · 15 failing  (the unimplemented() placeholders)     ║
║  THE 15 NEVER MOVE. A change in the count is a decision that moved by         ║
║  accident — stop and find it. Never adjust the test to restore the number.    ║
╚═══════════════════════════════════════════════════════════════════════════════╝

  0 ┃ WAKE
    ┃   Read the HANDOFF first, then the plan.
    ┃   The plan says what was intended. The handoff says what is true.
    ┃   Its "what to check first" list is the queue.
    ▼
  1 ┃ FRAME                                            ◆ USE-CASES, FIRST TOUCH
    ┃   One deliverable. Name it in the user's words.
    ┃   ├─ uc matrix list ....... which rows does this touch?
    ┃   ├─ no row for it? ....... WRITE THE ROW NOW — it is the acceptance
    ┃   │                         criteria, not end-of-task paperwork
    ┃   └─ architecture? ....... design with the user, Sidecar, before code
    ▼
  2 ┃ SPEC                                     ┌──────────────────────────────┐
    ┃   ★ I WRITE THE TESTS. Never a subagent. │ WHY: a delegated test once   │
    ┃   They must drive a REAL worker end to   │ passed against the very bug  │
    ┃   end — a unit test cannot see a wire    │ it was written to catch.     │
    ┃   that is not there.                     └──────────────────────────────┘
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
  6 ┃ VERIFY                                           ◆ USE-CASES, SECOND TOUCH
    ┃   Xcode MCP RunAllTests. I read the counts. Never the command line,
    ┃   never a subagent's claim that tests pass.
    ┃   ├─ baseline moved? ............ STOP. Investigate. Do not adjust.
    ┃   ├─ subagent pushed back? ...... TAKE IT SERIOUSLY. Mine was wrong once.
    ┃   └─ uc bind → uc verify --row → uc scan --json
    ┃      uc matrix validate must stay ok. Never fake a green.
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
    └──► back to 0 ─── until COMPLETE, BLOCKED or NEEDS INPUT

  ⚠ ANY red signal at any station: stop and surface it with the evidence.
    Never mutate an input or an expectation to make the light go green.
```

## The six rules that did the work

| | Rule | The failure it prevents |
|---|---|---|
| 0 | **Albus judges the plan before code, ≤5 rounds** | Building the wrong decomposition beautifully |
| 1 | **The baseline never moves** | A decision changing by accident, invisibly, under a green suite |
| 2 | **I write the tests, subagents implement** | A test written by the same reasoning that wrote the bug |
| 3 | **Every milestone proven by a real worker** | Components each individually proven, wired to nothing |
| 4 | **I verify, and read the counts myself** | Accepting "tests pass" as a fact when it is a claim |
| 5 | **use-cases at both ends, never just the end** | Acceptance becoming paperwork instead of criteria |

Rules 0 and 3 are the two ends of the same idea: **the expensive mistakes are
not in the code.** One is made before writing it and the other is made between
the pieces of it, and neither is visible to a passing test suite.

## What last night got wrong, so this cycle exists

- **use-cases was done at the end**, as a scramble, and turned out to have an
  always-fail verifier stub behind it. Station 1 now names the rows before any
  code, so that is discovered while it is still cheap.
- **The plan had no rule that a milestone must be proven end to end.** Two bugs
  walked through activation because of it. Station 7 is that rule.
- **The review rounds were nearly cut short at three.** The ceiling was raised
  to five mid-run and rounds four and five produced the no-build verdict and
  the blocker that reshaped the whole plan. Five is the ceiling for a reason;
  three would have shipped the wrong shape.
