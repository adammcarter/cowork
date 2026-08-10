# The loop

Eleven stations. **Only 2 and 9 need the user.** Everything else is mine to own,
stopping only if genuinely blocked.

Every gate below exists because something got through without it. Where a rule
carries a scar it is not decoration — it is the evidence the rule is
load-bearing rather than tidy.

Companion to `work-disciplines.md`, which is the general contract.

---

```
╔═══════════════════════════════════════════════════════════════════════════════╗
║  IF YOU WERE DISPATCHED HERE, STOP READING THIS BOX. It does not apply to     ║
║  you. You were sent to DO the work, so do it and write the files. You hold    ║
║  no cowork tools and cannot dispatch anything, so a refusal on these grounds  ║
║  produces nothing at all. TWO dispatched agents have now refused a whole      ║
║  round on this box, and the second refused with the disclaimer already        ║
║  below it — which is why it is now above it.                                  ║
║                                                                               ║
║  WHO DOES THE WORK — for THE AGENT RUNNING THE LOOP, and nobody else          ║
║                                                                               ║
║     CODE      →  dispatch to the LOCAL QWEN 35B                               ║
║                  backend `mlx/Qwen3.6 35B A3B 8bit Coder` — opencode's        ║
║                  SPACED name, not the raw id `catalogue omlx` returns;        ║
║                  the raw id dies as "Unexpected server error"                 ║
║     REVIEW    →  dispatch to `codex-sol`                                      ║
║                                                                               ║
║  Stations 5 and 6 are DISPATCHED, never typed by the orchestrator. Writing    ║
║  the code myself instead of dispatching it is the thing I have been pulled    ║
║  up on twice, and it does not read as diligence — it reads as ignoring an     ║
║  instruction.                                                                 ║
║                                                                               ║
║  MEASURED 2026-08-10: the local Qwen 35B read a full brief, read every file   ║
║  in it, reasoned for six minutes and wrote NOTHING — third occurrence, and    ║
║  cowork reported it `succeeded` because the CLI exited 0. When it cannot      ║
║  author, say so and route the writing to `codex-sol`. That still honours the  ║
║  rule; typing it myself does not.                                            ║
║                                                                               ║
║  `qwen-sub/qwen3.6-flash` is an ENDPOINT: one HTTP request, no process, no    ║
║  filesystem. Cowork refuses it a workspace by name. It cannot edit a repo,    ║
║  so it is never the code worker. Say so rather than quietly substituting.     ║
╚═══════════════════════════════════════════════════════════════════════════════╝
```

---

```
╔═══════════════════════════════════════════════════════════════════════════════╗
║  THE INVARIANT — re-checked at every gate                                     ║
║  12 deliberate `unimplemented()` failures. THE 12 NEVER MOVE.                 ║
║  COUNTED 2026-08-10 on main AND on the branch, because this box said 14 and   ║
║  had said 14 for long enough that a run would have chased two phantoms:       ║
║  DispatcherTests 9, GuardianRunTests 2, VerdictTests 1.                       ║
║                                                                               ║
║  A RED SET RAISES IT ON PURPOSE and that is not drift — station 5 adds its    ║
║  failures, station 6 removes them, and the number returns to 12. Say the      ║
║  expected figure out loud when the set lands, so the next gate can tell a     ║
║  red set apart from an accident.                                              ║
║                                                                               ║
║  The TOTAL grows as journeys are added; that is expected. Any OTHER change    ║
║  in the FAILURE count is a decision that moved by accident — stop and find    ║
║  it. Never adjust a test to restore the number.                               ║
╚═══════════════════════════════════════════════════════════════════════════════╝

  0 ┃ WORKTREE
    ┃   git worktree add ../<repo>-<topic> -b <topic>
    ┃   A direct SIBLING, never nested. Before anything else, because
    ┃   everything after this writes files. The hook blocks main and has
    ┃   already caught me once.
    ▼
  1 ┃ READ MY OWN RULES
    ┃   LOOP.md · work-disciplines.md · AGENTS.md · communication-style.md
    ┃   NOT from memory. I have twice worked from a summary of a document I
    ┃   wrote that same morning and dropped the one part that mattered.
    ▼
  2 ┃ FRAME                                          ◆ USER — A HARD STOP
    ┃   ASK, AND WAIT. This station is not satisfied by having been given a
    ┃   topic. `/implement list` names WHAT AREA; it does not say what the
    ┃   thing is for, what it must not do, or what "done" means — and those
    ┃   decide everything downstream.
    ┃
    ┃   ★ The ownership rules — do not stop for approval, do not hand work
    ┃     back — DO NOT APPLY HERE. They govern stations 3 to 8 and 10. At 2
    ┃     and 9 the user decides and I wait. Resolving that tension the
    ┃     other way is exactly how this station got skipped: an argument was
    ┃     read as a frame, and scope, shape and bounds were then chosen
    ┃     unilaterally and taken straight to review.
    ┃
    ┃   Ask the ONE question the rest falls out of, with real options.
    ┃   Root cause, not the symptom handed over.
    ▼
  3 ┃ SPIKE
    ┃   Quick wins. Is it feasible? Anything glaringly good or bad?
    ┃   Throwaway code — no TDD, no production standards, the minimum that
    ┃   answers "will this actually work?". DISCARD it and keep the findings:
    ┃   they are what station 4 argues over.
    ▼
  4 ┃ SPEC — with Albus                                    ≤5 rounds
    ┃   Work WITH Albus on the plan, spike findings ATTACHED. Run any further
    ┃   spikes Albus asks for and feed the answers back. Upload the plan —
    ┃   Albus cannot see the disk, and a path in a prompt is just characters.
    ┃   Stop when a round returns no genuine change, or at five.
    ┃   MORE THAN FIVE NEEDS THE USER.
    ▼
  5 ┃ RED — DISPATCHED TO QWEN                             ≤5 rounds
    ┃   Use-case rows AND failing tests. The row says WHAT TO BUILD, so it is
    ┃   written here and not afterwards.
    ┃   Then REPEAT with CODEX-SOL as the independent reviewer: is everything
    ┃   covered — every ADR clause, every logical and common-sense gap?
    ┃   Stop when a round finds nothing new, or at five.
    ┃   MORE THAN FIVE NEEDS THE USER.
    ▼
  6 ┃ GREEN — DISPATCHED TO QWEN
    ┃   Make all of red go green. Correct architecture, clean code, the
    ┃   repo's own idioms.
    ┃   ★ A DIFFERENT dispatch from the one that wrote the tests. A delegated
    ┃     test once passed against the very bug it was written to catch, and
    ┃     separating the two authors is what stops that.
    ▼
  7 ┃ CHECK IT WORKS
    ┃   Mine, not a subagent's. Sign off every previous station as correct.
    ┃   ├─ read EVERY changed file — a summary is not evidence
    ┃   ├─ its report's HEDGES are the map; reproduce any correctness
    ┃   │  claim MYSELF before acting on it
    ┃   ├─ Xcode MCP RunAllTests — read the counts; failure count moved? STOP
    ┃   ├─ register any new markers (`uc bind --register-existing`)
    ┃   ├─ uc verify --row → uc scan (exit 0, integrity errors 0)
    ┃   └─ the REAL BINARY, driving a real worker. Green tests are a signal;
    ┃      this is the gate.
    ▼
  8 ┃ COVERAGE — HOW CONFIDENT, HONESTLY?
    ┃   Two questions, answered with numbers rather than a feeling:
    ┃   ├─ how extensive is the coverage — unit tests AND use-case rows?
    ┃   │  every behaviour the spec names: is there a row, is there a test,
    ┃   │  and would either FAIL if the behaviour broke?
    ┃   └─ have they ALL been run, and are they ALL green? Not the slice's
    ┃      own suites — the whole suite, and every row of the matrix.
    ┃
    ┃   A gap found here is work, not a caveat: write the test, or say
    ┃   plainly at sign-off what is untested and why it could not be.
    ┃   "The tests I wrote pass" is not coverage. Coverage is the list of
    ┃   things that could break and which of them something would catch.
    ▼
  9 ┃ SIGN-OFF                                                       ◆ USER
    ┃   use-cases:use-cases-demo-prep FIRST, to rehearse and stage the
    ┃   showcase off-stage. Only take the user's attention once it is READY.
    ┃   High-value journeys, chosen with judgement — not every edge case.
    ┃   THE USER SIGNS OFF. I produce the evidence; they make the decision.
    ▼
  10┃ LAND
    ┃   Commit, push, /merge the worktree — which removes it and deletes the
    ┃   directory. Never hand-roll the merge; never leave a merged worktree.
    ┃   (Commits happen per logical step throughout 5–7; this is where the
    ┃   branch lands.)

  ⚠ ANY red signal at any station: stop and surface it with the evidence.
    Never mutate an input or an expectation to make the light go green.
```

---

## Station 3 · When a spike is worth ten minutes

Only when you cannot answer *"will this actually work?"* without running
something. Not for a design you already understand.

**It earned itself twice on 2026-08-04.** The descriptor-delivered working
directory rested on one assumption — that a `posix_spawn` fchdir action survives
`CLOEXEC_DEFAULT`. A throwaway C file answered it in ten minutes and returned
two things the plan did not know:

```
  ✔ it works, and the swap becomes unreachable rather than merely detected
  ⚠ the parent MUST hold the descriptor until posix_spawn RETURNS
        closing it earlier fails EBADF — a real constraint on where the
        handle lives, and not obvious
  ⚠ posix_spawn_file_actions_addfchdir_np is DEPRECATED as of macOS 26
        the plan named the deprecated spelling throughout
```

Both would otherwise have arrived mid-implementation, one as a build warning and
one as a design rework. The code was discarded; the findings went to Albus.

## Station 4 · How the judging runs

```
   ┌──── PLAN ◄─── revise ◄─── findings ◄─── ALBUS, JUDGING ADVERSARIALLY
   │                                          army_fresh(role: "adversary")
   └──────────────────────────────────────►   then army_follow_up — ONE chat,
                                              so it accumulates the argument
                                              instead of re-hearing it

   Save each round to docs/superpowers/reviews/. Record a DECLINED finding
   WITH its reason — one that later comes true and was never written down is
   the expensive kind.
```

**What it cost and bought, two plans, both 2026-08-04:**

| Plan | Rounds | Outcome |
|---|---|---|
| terminal states | v1–v4 no-build → v5 build | **the decomposition was the defect three rounds running** |
| workspace grants | five, every one no-build | the design SHRANK each time — a strength ladder, access policies and provisioning became one field and a flush fix |

The second is the more instructive: the same defect wore five costumes. The
mechanism was real every time and the **adjectives** were unearned.

## Station 5 · Red is not one thing — sort it into four

A report of "12 red" has said nothing and will be ignored by its third run.
Every red is exactly one of these, and the sorting IS the deliverable:

| | Category | Meaning | Do |
|---|---|---|---|
| 1 | **Passes** | performed, evidence recorded | nothing |
| 2 | **Not built yet** | the behaviour genuinely does not exist | **fine.** Say so plainly |
| 3 | **Harness missing** | it works; nothing can see it | fix the harness, not the code |
| 4 | **Actually broken** | claimed to work, does not | **this is what the gate is for** |

Categories 2 and 3 get conflated, and that is how a real gap hides behind *"oh,
that's just the stub"*. Category 4 is reported first, loudly, with the
reproduction.

## Station 7 · How a row proves itself

```
  uc verify --row <slug>
        │
        ▼
  use-cases/verifiers/run.sh          glue, because uc invokes a command
        │   slug → journeys.tsv → suite name
        ▼
  swift test --filter <Suite>         a Swift test in CoworkTests using
        │                             StdioClient — the client this repo
        ▼                             ALREADY had. Never write a second one,
  .build/release/cowork               in any language: a hand-rolled MCP
                                      client can pass or fail for protocol
                                      reasons indistinguishable from
                                      behaviour reasons.
```

Two ways to fail and telling them apart is the point: **the journey ran and the
behaviour did not hold** — a defect in cowork — versus **no journey is written**
— a gap in us. `uc` sees only pass or fail, so that lives in the message.

A row moves `planned → active` **only after its journey has run and passed.**
The pre-commit hook refuses the other order.

**Where a test lives:** `CoworkKitTests` for a rule, a vocabulary, an ordering.
`CoworkTests` for a JOURNEY — anything about a real process.

## Running subagents in parallel

Three at once is fine and was worth it — 33 journeys in a single pass. The rules
that made it safe, all learned by breaking them:

- **Split by FILE, never by topic.** Each agent owns whole `use-cases/*.yml`
  files nobody else touches.
- **Shared files are off limits**: `journeys.tsv`, `StdioClient.swift`,
  `JourneyStage.swift`. Each writes a fragment; I merge them.
- **Markers must be registered**, or the rows read `invalid`. Nineteen did.
- **A duplicate marker across two files is an error.** One row, one anchor —
  and a journey beats a unit suite, because the journey spawns something.

## The rules that did the work

| | Rule | The failure it prevents |
|---|---|---|
| 1 | **The 12 failures never move** | A decision changing by accident under a green suite |
| 2 | **The row is written at RED, never after** | Acceptance becoming a description of what you built |
| 3 | **Red and green are different agents** | A test written by the reasoning that wrote the bug |
| 4 | **Coverage gets an independent reviewer** | Missing a clause nobody thought to look for |
| 5 | **Every deliverable proven by a real worker** | Components each individually proven, wired to nothing |
| 6 | **I verify, and read the counts myself** | Accepting "tests pass" as fact when it is a claim |
| 7 | **A correctness claim is reproduced before acting** | Trusting a report, or fixing what was never broken |
| 8 | **Nothing shown until the showcase is ready** | Spending the user's attention on a rehearsal |

Rules 4 and 5 are two ends of one idea: **the expensive mistakes are not in the
code.** One is made before writing it, the other between the pieces of it, and a
passing suite sees neither.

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

  ✘ `swift` is blocked by a hook. Check the release binary's timestamp against
    the last Sources change rather than rebuilding blind.
```
