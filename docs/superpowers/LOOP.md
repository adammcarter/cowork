# The loop — the process, revised 2026-08-04 evening

Every gate below exists because something got through without it. Where a rule
carries a scar, that is not decoration — it is the evidence the rule is
load-bearing rather than tidy.

Companion to `work-disciplines.md`. That file is the general contract; this is
the cowork-specific cycle that satisfies it, and it follows the same order:
understand, agree, isolate, prove feasibility, then build.

---

## The cycle

```
╔═══════════════════════════════════════════════════════════════════════════════╗
║  THE INVARIANT — re-checked at every gate                                     ║
║  14 deliberate `unimplemented()` failures. THE 14 NEVER MOVE.                 ║
║  The TOTAL grows as journeys are added; that is expected and healthy. A       ║
║  change in the FAILURE count is a decision that moved by accident — stop and  ║
║  find it. Never adjust a test to restore the number.                          ║
╚═══════════════════════════════════════════════════════════════════════════════╝

  0 ┃ WAKE
    ┃   Read the HANDOFF first, then this file. NOT from memory — I have twice
    ┃   worked from a summary of a document I wrote that same morning, and both
    ┃   times dropped the one part that mattered.
    ▼
  1 ┃ FRAME ────────────────────────────────────── understand it, agree it
    ┃   What is the real problem? Root cause, not the symptom handed over.
    ┃   Agree the approach and the acceptance criteria WITH the user before
    ┃   any of it becomes a plan. Architecture? Draw it first.
    ▼
  2 ┃ PLAN — and Albus judges it ───────────────── ≤5 rounds, before any code
    ┃   Only now is there something to judge. A bugfix or a rename needs no
    ┃   round; say so and go. Anything that draws a boundary, moves a
    ┃   responsibility or decides an ordering gets judged first.
    ▼
  3 ┃ ISOLATE ──────────────────────────────────── a sibling worktree, not main
    ┃   git worktree add ../<repo>-<topic> -b <topic>
    ┃   The hook blocks a write to main, and it has already caught me once.
    ▼
  4 ┃ SPIKE ────────────────────────── ONLY when feasibility is genuinely open
    ┃   Skip it when you already know the answer. Take it when you cannot say
    ┃   "will this actually work?" without running something.
    ┃   Throwaway code, no TDD, no production standards — the minimum that
    ┃   answers the question. DISCARD it, and record what it established.
    ▼
  5 ┃ SPEC — the row AND the test, together        ◆ USE-CASES BELONG HERE
    ┃
    ┃   ★ THE ROW SAYS WHAT TO BUILD. Write or correct it HERE, in the red
    ┃     phase. A row written afterwards describes what you happened to
    ┃     build: it cannot fail, and a spec that cannot fail is not one.
    ┃
    ┃   ├─ uc matrix list ......... which rows does this touch?
    ┃   ├─ no row? ................ WRITE IT. it is the specification.
    ┃   ├─ a row that now lies? ... FIX IT BEFORE THE CODE, so the correction
    ┃   │                           is a decision and not a tidy-up
    ┃   └─ pick the test's HOME:
    ┃        CoworkKitTests ... a rule, a vocabulary, an ordering
    ┃        coworkTests ..... a JOURNEY: drives the built binary over MCP
    ┃                          stdio through StdioClient. Anything about a
    ┃                          real process lives here.
    ┃
    ┃   ★ I WRITE THE TESTS. Never a subagent — a delegated test once passed
    ┃     against the very bug it was written to catch.
    ▼
  6 ┃ RED
    ┃   Run them. They MUST fail, and the failure text must name the actual
    ┃   defect. No red, no spec — you have written a tautology.
    ▼
  7 ┃ BUILD
    ┃   Opus subagent implements against my tests. The brief carries: the spec
    ┃   file · the invariant it must not break · the baseline counts · "report
    ┃   every decision I did not specify".
    ▼
  8 ┃ READ                                     ┌──────────────────────────────┐
    ┃   Every changed file, myself. A summary  │ WHY: all three real bugs —   │
    ┃   is not evidence.                       │ declarations going dark, the │
    ┃   Its report's HEDGES are the map.       │ launch-window orphan, the    │
    ┃   A correctness claim gets REPRODUCED    │ cross-process cancel — were  │
    ┃   by me before I act on it.              │ named in a subagent's OWN    │
    ▼                                          │ report, flagged and declined.│
    ┃                                          └──────────────────────────────┘
  9 ┃ VERIFY                                        ◆ USE-CASES, CONFIRM ONLY
    ┃   Xcode MCP RunAllTests. I read the counts. Never the command line,
    ┃   never a subagent's claim that tests pass.
    ┃   ├─ failure count moved? ...... STOP. Investigate. Do not adjust.
    ┃   ├─ subagent pushed back? ..... TAKE IT SERIOUSLY. Mine was wrong once.
    ┃   ├─ new markers written? ...... REGISTER THEM: `uc bind
    ┃   │                              --register-existing`. Three agents once
    ┃   │                              left 19 rows `invalid` by skipping it.
    ┃   └─ uc verify --row → uc scan --json (exit 0, integrity errors 0)
    ┃      CONFIRMING a row written at station 5, not writing one now. If you
    ┃      are discovering rows here, you built without a spec.
    ▼
 10 ┃ PROVE
    ┃   The real binary, driving a real worker. Green tests are a signal;
    ┃   THIS is the gate. Check the release binary's timestamp against the
    ┃   last Sources change rather than rebuilding blind — `swift` is blocked
    ┃   by a hook, and rightly.
    ▼
 11 ┃ COMMIT
    ┃   One logical step. The message says WHY and names the failure
    ┃   prevented — not what the code does. No pushes unless asked.
    ▼
 12 ┃ RECORD
    ┃   Update the handoff: done · knowingly NOT done · what to check first.
    ▼
    ├──────► back to 5 ── while deliverables remain in this plan
    ▼
 13 ┃ SIGN-OFF GATE                     ◆ USE-CASES, FULL RUN, ≤5 ROUNDS
    ┃   ★ NOTHING IS SHOWN AS DONE UNTIL THIS HAS RUN.
    ┃   use-cases:use-cases-demo over the WHOLE deliverable — a real
    ┃   showcase against .build/release/cowork, never a walkthrough.
    ┃   Run it AGAIN, each round fed the last one's findings and asked what
    ┃   it did NOT cover. Stop when a round surfaces nothing new, or at five.
    ┃   One sweep does not see everything.
    ▼
    └──► hand over WITH the evidence ─ COMPLETE, BLOCKED or NEEDS INPUT
         THE USER SIGNS OFF. The gate produces evidence for that decision,
         never the decision itself.

  ⚠ ANY red signal at any station: stop and surface it with the evidence.
    Never mutate an input or an expectation to make the light go green.
```

---

## Station 2 · How the judging runs

```
╭─ ONCE PER PLAN ───────────────────────────────────────────────────────────────╮
│    ┌──── PLAN ◄─── revise ◄─── findings ◄─── ALBUS, JUDGING ADVERSARIALLY     │
│    │                                          army_fresh(role: "adversary")   │
│    └──────────────────────────────────────►   then army_follow_up — ONE chat, │
│                     UPLOAD the file (context[].path). Albus cannot see your   │
│                     disk; a path in a prompt is just characters.              │
│                                                                               │
│    STOP on whichever comes first:                                             │
│      ◆ a round returns no genuine change ....... the real signal              │
│      ◆ five rounds are spent ................... the hard ceiling             │
│                                                                               │
│    Save each round to docs/superpowers/reviews/. Record a DECLINED finding    │
│    WITH its reason — one that later comes true and was never written down     │
│    is the expensive kind.                                                     │
╰───────────────────────────────────────────────────────────────────────────────╯

  WHAT IT COST AND BOUGHT — two plans, both 2026-08-04
    terminal states   v1..v4 no-build → v5 build.
                      THE DECOMPOSITION WAS THE DEFECT THREE ROUNDS RUNNING.
    workspace grants  five rounds, every one no-build, and the design SHRANK
                      each time — a strength ladder, access policies and
                      provisioning became one field and a flush fix. The same
                      defect in five costumes: the mechanism was real and the
                      ADJECTIVES were unearned.
```

## Station 4 · When a spike is worth ten minutes

Only when you cannot answer *"will this actually work?"* without running
something. Not for a design you already understand.

**It earned itself twice on 2026-08-04.** The descriptor-delivered working
directory rested on one assumption — that a `posix_spawn` fchdir action survives
`CLOEXEC_DEFAULT`. A throwaway C file answered that in ten minutes and returned
two things the plan did not know:

```
  ✔ it works, and the swap becomes unreachable rather than detected
  ⚠ the parent MUST hold the descriptor open until posix_spawn RETURNS
        closing it earlier fails with EBADF — a real constraint on where the
        handle lives, and not obvious
  ⚠ posix_spawn_file_actions_addfchdir_np is DEPRECATED as of macOS 26
        the plan named the deprecated spelling throughout
```

Both would otherwise have arrived mid-implementation, one as a build warning and
one as a design rework. The code was discarded; the findings went into the plan.

---

## Red is not one thing — sort it into four, always

A gate that reports "12 red" has said nothing and will be ignored by its third
run. Every red row is exactly one of these, and the sorting IS the deliverable:

| | Category | Meaning | Do |
|---|---|---|---|
| 1 | **Passes** | performed, evidence recorded | nothing |
| 2 | **Not built yet** | the behaviour genuinely does not exist | **fine.** Say so plainly |
| 3 | **Harness missing** | the behaviour works; nothing can see it | fix the harness, not the code |
| 4 | **Actually broken** | claimed to work, does not | **this is what the gate is for** |

Categories 2 and 3 are the ones that get conflated, and conflating them is how a
real gap hides behind *"oh, that's just the stub"*. Category 4 is reported
first, loudly, with the reproduction.

## The acceptance harness — how a row proves itself

```
  uc verify --row <slug>
        │
        ▼
  use-cases/verifiers/run.sh          glue, because uc invokes a command
        │   slug → journeys.tsv → suite name
        ▼
  swift test --filter <Suite>         a Swift test in coworkTests using
        │                             StdioClient — the client this repo
        ▼                             ALREADY had. Never write a second one,
  .build/release/cowork               in any language. A hand-rolled MCP
                                      client can pass or fail for protocol
                                      reasons indistinguishable from
                                      behaviour reasons.
```

Two ways to fail, and telling them apart is the point: **the journey ran and the
behaviour did not hold** — a defect in cowork — versus **no journey is written**
— a gap in us. `uc` sees only pass or fail, so that distinction lives in the
message. Read it before concluding anything about the product.

A row moves `lifecycle: planned → active` **only after its journey has run and
passed.** The pre-commit hook refuses the other order.

## Running subagents in parallel

Three at once is fine and was worth it — 33 journeys in a single pass. The rules
that made it safe, all learned by breaking them:

- **Split by FILE, never by topic.** Each agent owns whole `use-cases/*.yml`
  files that nobody else touches.
- **Shared files are off limits**: `journeys.tsv`, `StdioClient.swift`,
  `JourneyStage.swift`. Each agent writes its own fragment; the orchestrator
  merges them.
- **Markers must be registered**, or the rows read `invalid`. Nineteen did.
- **A duplicate marker across two files is an error**, not a nicety. One row,
  one anchor — and a journey beats a unit suite, because the journey is the one
  that spawns something.

## The rules that did the work

| | Rule | The failure it prevents |
|---|---|---|
| 0 | **Albus judges the plan before code, ≤5 rounds** | Building the wrong decomposition beautifully |
| 1 | **The 14 failures never move** | A decision changing by accident under a green suite |
| 2 | **The row is written in the RED phase** | Acceptance becoming a description of what you built |
| 3 | **I write the tests, subagents implement** | A test written by the reasoning that wrote the bug |
| 4 | **Every deliverable proven by a real worker** | Components each individually proven, wired to nothing |
| 5 | **I verify, and read the counts myself** | Accepting "tests pass" as fact when it is a claim |
| 6 | **A correctness claim is reproduced before acting** | Trusting a report, or fixing what was never broken |
| 7 | **Nothing shown as done before the sign-off gate** | Handing over work whose acceptance nobody performed |

Rules 0 and 4 are the two ends of one idea: **the expensive mistakes are not in
the code.** One is made before writing it, the other between the pieces of it,
and a passing suite sees neither.

## Hazards, learned the hard way

```
  ✘ a subagent that runs `opencode` raises a modal Xcode permission dialog
    that wedges EVERY Xcode MCP call for the session. The symptom looks like
    a broken test runner, not a dialog.

  ✘ python as a test harness measures itself: /usr/bin/python3's xcrun shim
    injects SDKROOT/CPATH into a child, which produced a false positive
    against the environment allow-list. Use /bin/sh workers.

  ✘ a gate only a bypass can clear teaches the bypass. The push gate did not
    recognise this repo's own blessed test runner, so testing CORRECTLY left
    it refusing — and the only ways through were a forbidden command or an
    override token.

  ✘ delegated tests can pass against the bug they were written for. That is
    why the spec station is not delegated.
```
