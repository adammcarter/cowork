---
description: Run the cowork implementation loop end to end — worktree to merge
argument-hint: [what to build, or nothing to pick from the handoff]
---

Run the loop in `docs/superpowers/LOOP.md` for: **$ARGUMENTS**

If that is empty, take the next item from the handoff's "what to check first"
list and say which one you took.

**Read `docs/superpowers/LOOP.md` now, in full, before doing anything.** Not
from memory. The stations below are an index to it, not a replacement for it —
every one of them has a reason attached in that file, and the reasons are why
they work.

```
  0 ┃ WORKTREE ..................... sibling, never main
  1 ┃ READ MY OWN RULES ............ loop · work-disciplines · agents · comms
  2 ┃ FRAME ........................ one bite-sized deliverable      ◆ USER
  3 ┃ SPIKE ........................ feasible? throwaway. keep findings.
  4 ┃ SPEC — with Albus ............ findings ATTACHED. ≤5 rounds
  5 ┃ RED — subagent ............... rows AND failing tests, then an
    ▼                                INDEPENDENT coverage review. ≤5 rounds
  6 ┃ GREEN — a DIFFERENT subagent . make red go green
  7 ┃ CHECK IT WORKS ............... mine. every file · counts · uc verify ·
    ▼                                the real binary. sign off 0–6.
  8 ┃ SIGN-OFF ..................... demo-prep FIRST, then show it   ◆ USER
  9 ┃ LAND ......................... commit · push · /merge the worktree
```

## Non-negotiable

- **Only stations 2 and 8 involve the user.** Everything else is yours. Do not
  stop for approval, do not hand executable work back, do not narrate. Stop only
  when genuinely blocked, or at a round ceiling.
- **≤5 rounds at station 4 and at station 5.** Exceeding either needs the user's
  explicit approval — ask once, plainly, with what the extra round would buy.
- **Red and green are DIFFERENT subagents.** A delegated test once passed against
  the very bug it was written to catch.
- **The 14 `unimplemented()` failures never move.** The total grows as journeys
  are added; a change in the FAILURE count is a decision that moved by accident.
  Stop and find it. Never adjust a test to restore the number.
- **Xcode MCP for every test run**, never the command line, and read the counts
  yourself. Never accept a subagent's claim that tests pass.
- **Reproduce a correctness claim yourself** before acting on it. All three real
  bugs in this milestone were named in a subagent's own report.
- **Never a test that inspects Swift source text.**
- **Payloads conspicuous, never destructive.** Canary `/tmp/cowork-must-not-exist`,
  asserted absent before AND after.
- **Report in plain English.** Lead with the outcome. Short. The user has asked
  for this more than once.
