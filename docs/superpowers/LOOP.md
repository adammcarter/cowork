# The loop — the process that worked, written down

Distilled from the overnight run of 2026-08-04, which landed five milestones and
then caught two orphan bugs that no unit test could see. Every gate below exists
because something got through without it.

Companion to `work-disciplines.md`. That file is the general contract; this is
the cowork-specific cycle that satisfies it.

---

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

## The five rules that did the work

| | Rule | The failure it prevents |
|---|---|---|
| 1 | **The baseline never moves** | A decision changing by accident, invisibly, under a green suite |
| 2 | **I write the tests, subagents implement** | A test written by the same reasoning that wrote the bug |
| 3 | **Every milestone proven by a real worker** | Components each individually proven, wired to nothing |
| 4 | **I verify, and read the counts myself** | Accepting "tests pass" as a fact when it is a claim |
| 5 | **use-cases at both ends, never just the end** | Acceptance becoming paperwork instead of criteria |

## What last night got wrong, so this cycle exists

- **use-cases was done at the end**, as a scramble, and turned out to have no
  verifier harness behind it at all. Station 1 now names the rows before any
  code, so that is discovered while it is still cheap.
- **Five adversarial review rounds preceded the build** and were worth every
  one — the decomposition was the defect three rounds running. That belongs
  before station 1 for anything with a design in it, not inside the cycle.
- **The plan had no rule that a milestone must be proven end to end.** Two bugs
  walked through activation because of it. Station 7 is that rule.
