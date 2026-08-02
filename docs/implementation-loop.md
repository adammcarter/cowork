# The implementation loop

How the next cowork tools get built. Distilled from the `dispatch` slice, which
worked.

The unit of work is **one tool**. The unit of progress inside it is **one named
behaviour**. The failing-test count is the ledger: run the suite and the red
names say exactly what is left.

---

## The loop

```text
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
        └──▶ back to 4 — about four behaviours, then:
        ▼
  7. COMMIT ....... one logical step. Push when asked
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
| 3 | The original cowork repo | Behaviours that only exist because something broke: regression-ledger entries, defect commits, old acceptance rows. This is the knowledge no amount of thinking reproduces |
| 4 | Adversarial reading | 0/1/many · empty vs absent · concurrent · what if the collaborator fails · what if the caller lies · what does a refusal leave behind |

Two habits that make the sweeps pay:

- **Name what the ADR forbids, not just what it requires.** Half of `dispatch`'s
  contract is refusals, and every one is a behaviour someone can regress.
- **When a sweep finds a behaviour no ADR decides, it is a gate, not a test.**
  Write it down, surface it, and let the ruling land in the ADR first. The
  empty-task rule arrived exactly that way.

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
| A behaviour no ADR decides | Implementing it invents the contract by accident. Surface the tension and a recommendation; the ruling lands in the ADR first |
| A new type shape or collaborator | Expensive to reverse, and it changes every test downstream |
| An ADR amendment | Canonical record: needs the token and its own reviewable commit |
| Anything destructive or outward-facing | Pushes, merges, deletions |
| A question, not a directive | "let's discuss", "are we happy with X" mean **answer only** — no edits |

Standing: no delegating to other agents unless asked by name; no commits until
asked.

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
