# Milestone 2 — what the loudly failing tests are asking for

Milestone 1 proved the sentence: an MCP client calls `dispatch`, a real
opencode job runs, and the call comes back saying it succeeded. All 13 scopes
are ticked and pushed.

What is left is **18 named tests that fail on purpose**. They are not a backlog
of ideas — every one is a behaviour the ADRs already decided and the rewrite has
not yet built, failing loudly so it cannot be forgotten. They are also not one
scope: they are four, and the order below is the order the dependencies allow.

---

## The shape of what remains

```
  M2  CONTAINMENT      what a child is born with, and what it may reach
       ↓                (ADR 002, 006, 022 — the security-shaped group)
  M3  BOUNDS           a worker that never finishes, and a task too big to deliver
       ↓                (ADR 020 — timeouts, idle, partial writes)
  M4  WORKSPACES       a worktree provisioned, refused, and never shared
       ↓                (ADR 023 — the grant made real)
  M5  THE STATION      a dispatch that outlives its caller
                        (ADR 029, 022 — and the asynchrony #1 deferred)
```

`endpoint dispatch` and `lineage` sit outside this ladder: the first needs the
turn loop (ADR 003, 008, 009), the second needs the station. Both stay named and
red until their milestone.

---

## M2 · Containment — the next scope

**Why first.** It is the only group where the gap is a *security* gap rather
than a missing feature, and ADR 006 clause 5 has been quietly untrue since S2:
`ProcessSpawner` lays the backend's entries over the inherited environment, so
every variable in cowork's own process reaches every worker. That is convenient
and it is exactly what the ADR forbids.

**The named tests it turns green.**

| Test | ADR |
|---|---|
| `builds the child environment explicitly, inheriting nothing wholesale` | 006 clause 5 |
| `spawns the child with exactly the declared handles and a clean signal mask` | 022 clause 4 |
| `catches a workspace swapped after resolution` | 023 |

**What it must decide.** Clause 5 wants "a documented allow-list of account and
operating-system values captured at startup". That list does not exist yet and
the ADR does not enumerate it — deciding it is the scope's real work, and it
belongs in `decisions-to-audit.md` because getting it wrong breaks every agent
that needs `PATH` while leaking whatever it is too generous with.

**What it must NOT do.** Process groups, kill escalation, the guardian and the
death pipe (ADR 022 clauses 1, 3, 6–8) are M5's — they need something that
outlives the call, which is the same thing #1 deferred. This scope is only what
the child is *born* with.

---

## Carried forward from milestone 1

- **`isolate` and `standing_file` are parsed and performed by nobody.** Reported
  as `parsedButNotPerformed`, so nothing claims otherwise, but a user who wrote
  either key still does not get it. `standing_file` is M2-adjacent — writing the
  file is small; the refusals around it (`refuses standing instructions the
  backend cannot carry`) are M3's.
- **Ten entries in `decisions-to-audit.md`** are unaudited. Two would change
  code if the audit disagrees: #7 (what "selecting never widens" means) and #9
  (a row this build cannot run stays visible rather than vanishing).
- **The pre-push hook cannot see Xcode MCP runs**, so every push from this repo
  trips it. Either the hook learns about MCP or the repo is exempted — a
  decision, not a workaround to keep repeating.
