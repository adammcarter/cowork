# The implementation loop

How the next cowork tools get built. Distilled from the `dispatch` slice, which
worked.

The unit of work is **one tool**. The unit of progress inside it is **one named
behaviour**. The failing-test count is the ledger: run the suite and the red
names say exactly what is left.

---

## The loop

```text
  0. SCOPE ........ ONE logical part of the slice, in one sentence, taken in
                    order. It is what this commit delivers and nothing else.
                    Write down what is deliberately NOT in it
        │
  1. NAME ......... every behaviour combed from the ADRs AND the original 
  					cowork repo - BE THOROUGH, as an EMPTY test
                    · suite name == file name
                    · test names short and verb-first
                    · body is `unimplemented()` — it FAILS on purpose
        │
        └──▶ SWEEP AGAIN, from a source you have not read yet, until a
             whole pass adds nothing. One pass is never enough — the
             dispatch suite took four (see NAME, below)
        │
  2. MIRROR ....... use-cases rows mirror the names
                    `uc matrix validate` clean before going further
        │
  3. SORT ......... free now · needs a decision · needs a collaborator
        │
        ├─ needs a decision? ─────────────────────▶ STOP: ask
        ▼
  4. RED .......... write ONE body. Run it. It must fail for the HONEST
                    reason — a compile error is not a red test
        │
  5. GREEN ........ smallest production change. Run the whole suite
        │
  6. BITE ......... break the production code on purpose; the test must go
                    red with a precise message; revert
        │
        └──▶ back to 4 until the scope from step 0 is done
        ▼
  7. REVIEW ....... Sirius reads the diff. Fix what is right, argue what is
                    not, in writing. THREE ROUNDS MAX for the whole feature
        │
  8. COMMIT ....... the scope from step 0, in one commit. Push when asked
        │
  9. TRACK ........ mark it done in BOTH task lists — the session list and
                    overnight-plan.md — before starting the next scope
```

---

## NAME — sweep until a pass adds nothing

Naming is the step that decides what gets built, so it is the step worth doing
several times. The `dispatch` suite reached its real shape on the fourth pass,
not the first: eight names became twenty-two, then twenty-seven, then
twenty-nine. Nothing was wrong with the earlier passes except that each was
read from fewer places than the next.

Each sweep reads a **different source** and adds only what that source
justifies. Stop when a whole pass adds nothing.

| Sweep | Source | What it finds |
|---|---|---|
| 1 | The tool's own ADR | The headline contract. Always looks complete. It is not |
| 2 | Every ADR that names the tool (`rg` the whole set) | The obligations other decisions place on it — a tool's contract is mostly written elsewhere |
| 3 | **The original cowork (`../cowork`)** | It already implements this. Read the type that does the job before naming anything: its shape is earned, and its comments record scars — measured defects, regression-ledger entries, old acceptance rows — that no amount of reasoning reproduces. Take the shapes and the scars; leave the machinery this rewrite is shedding |
| 4 | Adversarial reading | 0/1/many · empty vs absent · concurrent · what if the collaborator fails · what if the caller lies · what does a refusal leave behind |

Two habits that make the sweeps pay:

- **Name what the ADR forbids, not just what it requires.** Half of `dispatch`'s
  contract is refusals, and every one is a behaviour someone can regress.
- **When a sweep finds a behaviour no ADR decides, it is a gate, not a test.**
  Write it down, surface it, and let the ruling land in the ADR first. The
  empty-task rule arrived exactly that way.

---

## SCOPE — one logical part, in order

Before naming anything, write the one sentence this commit delivers, taken from
the slice in order. Then write the line that matters more: **what is
deliberately not in it.**

A good scope is one type or one seam — "the invocation a descriptor builds from
a task", "the spawner returns what the run produced". If the sentence needs an
"and", it is two scopes.

The scope is also the review's brief. A reviewer who knows what was excluded on
purpose spends its round on the code instead of listing what is missing.

---

## REVIEW — Sirius, three rounds, then move

A separate model reads the work. **Sirius** — `codex-sol`, `gpt-5.6-sol` at
`xhigh` — dispatched through cowork. A different family from the author is the
whole point: it does not share this session's blind spots.

**What it gets:** the scope sentence and its exclusions, the diff, the ADR
clauses that decided the behaviour, and the test output. Point it at
`../cowork` too — a reviewer that knows the legacy shape catches a rediscovered
mistake faster than one reasoning from scratch.

**What it is asked:** does the code do what the scope says · does it match the
ADRs it cites · do the tests actually pin the behaviour they name, or would
they pass against a broken implementation · does the shape fit the house style
(decisions separate from I/O, refusals as named cases, faults distinct from
refusals) · what is missing that the scope claims to cover.

**What it is not asked:** whether the excluded things should be included, style
preferences, or anything about a later scope.

**Three rounds for the whole feature, total.** Round one is normal. Round two
happens when round one found something real. Round three is already a smell —
after it, take the best of what is left and move on. The exception is
genuinely-broken: wrong behaviour, an ADR contradicted, or a test that cannot
fail. Bureaucracy is not a substitute for judgement, and a fourth round has
never once been where the value was.

**Disagreement is resolved in writing, not by deference.** A finding that is
wrong gets a one-line rebuttal in the commit message or
`decisions-to-audit.md`. The author owns the outcome; the reviewer owns the
challenge.

---

## Waiting is active, never passive

Whenever something else holds the work — a review in flight, a long build, any
background task — **check on it directly**. Do not sit on a notification and
assume it will arrive.

Monitors die. Wakeups get cancelled. A worker can fail in a way that emits no
event at all. Silence is not progress, and a wait that produces nothing for a
long time is a fault to investigate, not patience to admire.

- Ask the thing itself for its status (`cowork status`, `cowork wait`, the
  build log), rather than waiting for something to tell you.
- If a check says still-running, do something useful in the meantime — write
  the acceptance rows, sweep the next scope's sources — then check again.
- If a check says gone, failed, or impossibly quiet: say so, and either
  re-dispatch or proceed without it. Never let a dead dependency masquerade as
  work in progress.

The test: if the thing you are waiting on died silently right now, how long
before you would notice? If the answer is "when someone asks", the wait is
passive — fix it.

---

## TRACK — both lists, before the next scope

Two lists, updated together, immediately after the commit and before any work
on the next scope begins:

- **The session task list** — status to `completed`. It is what a live watcher
  sees.
- **`overnight-plan.md`** — tick the row in the slice table. It is what
  survives the session ending.

Neither is optional and neither replaces the other: the session list vanishes
with the session, and the doc is invisible while work is in flight. A scope
marked done in one but not the other is worse than untracked, because the two
then disagree about what happened.

If a scope stopped short — a gate, a stall, a partial — say so in both, in the
same words, and name what remains. "Done" means committed and reviewed, not
"mostly working".

---

## This is the foundation, not a demo

Every tool built this way is also the load-bearing shape everything after it
sits on. "Smallest thing that works" applies to **how much is built**, never to
**what shape it takes**: build less, but build it in the shape that survives.

The practical test, applied to every decision: *if this turns out to be
temporary, what has to change with it?* A temporary answer behind a permanent
signature is cheap. A temporary shape that the next five tools then match is
not — it stops being temporary the moment something else copies it.

Concretely, that means public signatures follow the ADR contract even when the
implementation behind them is a simplification; a seam exists where the ADRs
put a boundary, not where today's code happens to split; and a type says what a
thing *is*, not what this week's version does with it.

---

## The rules that earned their place

Each came from something that went wrong or got caught. Not style preferences.

**Decisions and I/O are different subjects.** A tool's own suite tests what it
*decides* — no filesystem, no processes, no sleeps. A collaborator's suite
tests what it *performs*, with the real thing. When a test fixture starts
growing machinery — writing scripts, polling files, sleeping — that is the
design saying a seam is missing, not the fixture asking for more code.

**Refusals are named, not phrased.** Error cases carry structured payloads
(`.noSuchBackend(named:configured:)`), never prose to grep; wording lives
separately in `message`. Matching a substring tests today's phrasing; matching
a case tests the contract.

**A fault is not a refusal.** `.refused` is the caller's to correct and happens
before any side effect. `.fault` is cowork failing at its own job. Neither is
ever an acknowledgement. A `try?` around a collaborator is how this gets broken
silently — treat one as a defect on sight.

**Unwritten work fails loudly.** Every named-but-unwritten behaviour calls
`unimplemented()`. An empty body passes, and a passing test for a behaviour
nobody wrote is how undone work hides in a green suite. The cost, accepted: the
suite is red until a tool is finished, so regressions show as the failure
**count** moving, not as a colour change.

**Prove the test bites.** After green, break the production code deliberately,
watch the test fail with a precise message, revert. This is what caught the
record-before-spawn ordering being untested by the test that claimed it.

**Test payloads are conspicuous, never destructive.** Injection-shaped strings
name one canary path (`/tmp/cowork-must-not-exist`) and the test asserts it
does not exist. If a barrier breaks, the suite fails loudly rather than
damaging a machine.

**0 / 1 / many.** Anything that mints or starts gets a concurrent case.

---

## Verification

- **Xcode MCP only.** `RunAllTests` is the trustworthy signal.
- **`RunSomeTests` can lie on parameterised tests** — it replayed a payload
  that no longer existed in the source. Iterate with it; never conclude with it.
- **A renamed test target leaves a stale scheme reference** and the suite then
  reports *0 tests* — green by absence. After a rename, check the count.
- **`.build` is exclusive.** Never build while something else edits the package.

---

## Stop and ask

Everything else is ordinary in-scope work — do it without asking.

| Gate | Why |
|---|---|
| A new type shape or collaborator | Expensive to reverse, and it changes every test downstream |
| An ADR amendment | Canonical record: needs the token and its own reviewable commit |
| Anything destructive or outward-facing | Pushes, merges, deletions |
| A question, not a directive | "let's discuss", "are we happy with X" mean **answer only** — no edits |

Standing: no commits until asked. No delegating to other agents except the
review step, which is Sirius by name.

### The ADRs decide, until they can't

Follow the ADR. Where one is obviously wrong, contradicts another, or simply
does not say — **decide, build, and write the decision down** in
`docs/decisions-to-audit.md` for review. Do not stall waiting for a ruling, and
do not pretend the ADR said something it didn't.

A note is three lines: what the ADR says (or fails to say), what was decided
instead, and what would change if the audit disagrees. If the audit disagrees,
that note becomes the ADR amendment.

This applies to contract gaps only. A new collaborator or a reshaped type is
still a gate — those are architecture, not interpretation.

---

## Done, per tool

1. Every ADR clause for the tool is a named test — passing, or failing loudly
   as `unimplemented()`.
2. The tool's own suite needs no filesystem, no processes, no sleeps.
3. Refusals are enum cases with payloads; faults are distinct from refusals.
4. Each implemented behaviour was shown red before green, and shown to bite
   after.
5. `uc matrix validate` clean, rows mirroring the tests.
6. Committed in logical steps.

Green means the decisions are right. It does not mean the product works — the
vertical slice is what proves that.

---

## Next few features

1. **`dispatch`** — decisions done. Needs the filesystem `DispatchRecords`
   store to be real rather than a spy.
2. **The MCP layer** — `main.swift` translates one tool onto `Dispatcher`. One
   end-to-end test over real stdio; the contract is already tested underneath.
3. **`status`** — reads the record store. First proof the store is real.
4. **`output`** — needs worker output captured, which grows `Spawn`.
5. **`cancel`** — needs the worker still reachable: the first time a dispatch
   is a live thing rather than a decision.

Steps 4 and 5 reach the station and lifecycle ADRs (017, 018, 022) and are
substantially bigger than everything before them. Expect a gate there.
