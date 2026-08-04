# AGENTS.md — how work is done in this repo

Read this first. It is short on purpose; the detail lives in two documents this
one points at.

```
  ┌──────────────────────────────────────────────────────────────────────┐
  │  START HERE, EVERY SESSION                                           │
  │                                                                      │
  │  1 · docs/superpowers/HANDOFF-*.md ....... what is TRUE right now.   │
  │       the plan says what was intended; the handoff says what shipped │
  │       its "what to check first" list is your queue                   │
  │                                                                      │
  │  2 · docs/superpowers/LOOP.md ............ HOW work is done here.    │
  │       eleven stations, wake → sign-off, and the reason each one      │
  │       exists is a bug that got through without it                    │
  └──────────────────────────────────────────────────────────────────────┘
```

## The process, in one screen

```
  0 ┃ WAKE ......................... the handoff, then LOOP.md — not memory
  1 ┃ FRAME ........................ the real problem, agreed with the user
  2 ┃ PLAN — judged by Albus ....... ≤5 rounds. only now is there a plan
  3 ┃ ISOLATE ...................... a sibling worktree, never main
  4 ┃ SPIKE ........................ ONLY if feasibility is genuinely open
    ▼                                throwaway · discard it · keep the findings
  5 ┃ SPEC — the row AND the test .. the row says WHAT TO BUILD
    ▼                                the OWNER writes the tests, never a subagent
  6 ┃ RED .......................... the failure must name the defect
  7 ┃ BUILD ........................ subagent, against those tests
  8 ┃ READ ......................... every file. its hedges are the map.
    ▼                                a correctness claim gets reproduced first
  9 ┃ VERIFY ....................... Xcode MCP · register markers · uc verify
 10 ┃ PROVE ........................ the real binary, a real worker
 11 ┃ COMMIT ....................... says WHY, names the failure prevented
 12 ┃ RECORD ....................... handoff: done · NOT done · check first
    ▼      └──► back to 5 while deliverables remain
 13 ┃ SIGN-OFF GATE ................ demo agent, ≤5 rounds
    ▼                                the user signs off. never you.
```

Full detail, and the failure each station prevents: **`docs/superpowers/LOOP.md`**.

## The invariants

```
  THE BASELINE NEVER MOVES
      the failing count is deliberate `unimplemented()` placeholders.
      a change in it means a decision moved BY ACCIDENT — stop and find
      it. never adjust a test to restore the number.

  COWORK NEVER STATES WHAT IT HAS NOT ESTABLISHED
      a verdict carries its STRENGTH. containment has no `clean` case,
      because nothing performs that check. absent evidence is never
      filled in with success. this rule has killed more bad design in
      this repo than any other.

  NO PER-AGENT CODE, EVER
      cowork cannot recognise an agent, so it can never mis-recognise
      one. every backend is a row in the user's TOML. nothing is
      inferred from a row's name.

  A UNIT TEST CANNOT SEE A WIRE THAT IS NOT THERE
      two shipped bugs passed a green suite because every test proved
      one component alone. every deliverable needs something that runs
      a real worker end to end.
```

## Communicating

**Visual first.** When something has shape — a flow, a comparison, a set of
states, a before-and-after — draw it. Prose supports the diagram, not the other
way round. Plain ASCII, boxed, aligned. Like this:

```
  BEFORE                          AFTER
  ──────                          ─────
  one job, two mechanisms         one job, one mechanism
      │                                │
      └── the bug lived here           └── and cannot live here now
```

Say what changed and what it cost. Mark what is unproven as unproven. If a
round of review returns "no-build", that is the most useful outcome available —
report it as a gift, not a setback.

## Hazards learned the hard way

```
  ✘ a subagent that runs `opencode` raises a modal Xcode permission
    dialog that wedges EVERY Xcode MCP call for the session.
    the symptom looks like a broken test runner, not a dialog.

  ✘ the sign-off gate has two locks in series: the journey verifier is
    an always-fail stub, AND every row is `planned` — the showcase
    planner excludes a planned row before the verifier is consulted.

  ✘ delegated tests can pass against the bug they were written for.
    that is why station 2 is not delegated.
```
