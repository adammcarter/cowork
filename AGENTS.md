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
  0 ┃ ALBUS JUDGES THE PLAN ....... ≤5 rounds, before any code
    ▼                               stop when a round finds nothing new
  1 ┃ FRAME ...................... name the use-case rows NOW
  2 ┃ SPEC ....................... the OWNER writes the tests, never a
    ▼                               subagent — and they run a REAL worker
  3 ┃ RED ........................ the failure text must name the defect
  4 ┃ BUILD ...................... subagent implements against the tests
  5 ┃ READ ....................... every changed file, yourself.
    ▼                               its report's hedges are the map
  6 ┃ VERIFY ..................... Xcode MCP. read the counts yourself
  7 ┃ PROVE ...................... the real binary, a real worker
  8 ┃ COMMIT ..................... one step; the message says WHY
  9 ┃ RECORD ..................... update the handoff
 10 ┃ SIGN-OFF GATE .............. use-cases demo subagent, ≤5 rounds
    ▼                               nothing is shown as done until it runs
      the user signs off. never you.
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
