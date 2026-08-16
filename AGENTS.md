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
  │       LOCAL ONLY — see below. no handoff on a fresh clone.           │
  │                                                                      │
  │  2 · docs/superpowers/LOOP.md ............ HOW work is done here.    │
  │       eleven stations, wake → sign-off, and the reason each one      │
  │       exists is a bug that got through without it                    │
  └──────────────────────────────────────────────────────────────────────┘
```

**Everything under `docs/superpowers/` except `LOOP.md` is untracked**, along with
`docs/evidence/`, `docs/audits/` and the loose plans and matrices in `docs/`.
Specs, adversarial rounds, plans, handoffs and sweep output are what a session
produced while building something — they are not this product's documentation,
and by v0.1.0 there were 155 of them against 55 decision records.

They are still written to the same paths and git history still holds every one.
What changes is that a clone has only `docs/adrs/` and `LOOP.md`, so **a fresh
checkout has no handoff and step 1 above has nothing to read** — start from
`LOOP.md` and the task at hand instead of hunting for a file that was never
pushed.

## The process, in one screen

```
  ONLY 2 AND 9 NEED THE USER. The rest are mine, stopping only if blocked.

  0 ┃ WORKTREE ..................... a sibling, never main. before anything.
  1 ┃ READ MY OWN RULES ............ loop · work-disciplines · agents · comms
    ▼                                not from memory
  2 ┃ FRAME ........................ one bite-sized deliverable      ◆ USER
  3 ┃ SPIKE ........................ feasible? anything glaring?
    ▼                                throwaway · discard it · keep the findings
  4 ┃ SPEC — with Albus ............ spike findings ATTACHED. ≤5 rounds
  5 ┃ RED — DISPATCH TO QWEN ....... rows AND failing tests, then a
    ▼                                CODEX-SOL coverage review. ≤5 rounds
  6 ┃ GREEN — A SECOND QWEN DISPATCH  make red go green
  7 ┃ CHECK IT WORKS ............... mine. every file · counts · uc verify ·
    ▼                                the real binary. sign off 0–6.
  8 ┃ COVERAGE ..................... how confident, honestly? every named
    ▼                                behaviour has a row AND a test that would
    ▼                                FAIL if it broke — whole suite, all rows
  9 ┃ SIGN-OFF ..................... demo-prep FIRST, then show it   ◆ USER
  10┃ LAND ......................... commit · push · /merge the worktree
```

Full detail, and the failure each station prevents: **`docs/superpowers/LOOP.md`**.

## Who does the work

```
  CODE    →  the LOCAL QWEN 35B, cowork backend `omlx-qwen-35b-a3b`
  REVIEW  →  `codex-sol`
```

Standing, not per-task. Stations 5 and 6 are DISPATCHED, never typed by the
agent running the loop — **and that rule binds the orchestrator alone.** An
agent that has been dispatched does the work itself: it holds no cowork tools,
cannot dispatch, and a round where it refuses on this rule is a round nobody
did. `qwen-sub/qwen3.6-flash` is an endpoint — one HTTP
request, no process, no filesystem — so it can think about code and can never
edit a repo.

## The invariants

```
  THE BASELINE NEVER MOVES
      the suite carries ZERO deliberate failures. ANY RED IS A REAL ONE
      — stop and find it, and never adjust a test to restore a number.
      measured 2026-08-16 on 9828d56: 3039 parameterised cases, 3038
      green. `unimplemented()` appears once in the whole tree and it is
      inside a comment. the one red was `ARecordChangesOnlyWhenIts
      DispatchDoes/"standing prose carrying the fence..."`, which passes
      when re-run alone — a load-sensitive FLAKE, and a real defect too.
      a flake is red you have not diagnosed yet, not red you may keep.

  COWORK NEVER STATES WHAT IT HAS NOT ESTABLISHED
      a verdict carries its STRENGTH. absent evidence is never filled
      in with success. `containment: clean` is NARROW and EARNED — the
      declared discovery mechanisms ran and found no verified survivor
      (`Status.swift:185`, ADR 022 clause 11) — and is never a synonym
      for "nothing went wrong". this rule has killed more bad design in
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
