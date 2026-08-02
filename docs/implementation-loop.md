# The implementation loop

How cowork gets built, distilled from the `dispatch` slice that worked. It is
written down so the next tool costs less than the last one, and so the parts
that need a human decision are visible before they are reached rather than
after.

The unit of work is **one tool** (`dispatch`, `status`, `output`, `cancel`, …).
The unit of progress inside it is **one named behaviour**.

---

## The loop

```text
  0. GROUND ....... read the ADR clauses that decide this tool, plus the rows
                    the pre-reset matrix already paid for (084142f^)
        │
  1. NAME ......... write every behaviour as an EMPTY test, named
                    · one suite per file, suite name == file name
                    · test names short and verb-first
                    · body is `unimplemented()` — it FAILS on purpose
        │
  2. MIRROR ....... use-cases rows mirror the names, with provenance
                    `uc matrix validate` clean before going further
        │
        ├─ a name has no ADR behind it? ──────────▶ STOP: ask (see gates)
        ▼
  3. SORT ......... split the names three ways:
                    free now · needs one decision · needs a collaborator
        │
        ├─ needs a decision? ─────────────────────▶ STOP: ask (see gates)
        ▼
  4. RED .......... write ONE body. Run it. It must fail for the HONEST
                    reason — a compile error is not a red test
        │
  5. GREEN ........ smallest production change. Run the whole suite
        │
  6. BITE ......... break the production code on purpose; the test must go
                    red with a precise message; revert
        │
        └──▶ back to 4 until the batch is done
        ▼
  7. COMMIT ....... one logical step, pushed
```

Repeat 4–6 per behaviour. Repeat the whole loop per tool.

---

## The rules that earned their place

Each of these came from something that actually went wrong or was actually
caught this session. They are not style preferences.

**Decisions and I/O are different subjects.** A tool's own suite tests what it
*decides*; a collaborator's suite tests what it *performs*. `DispatcherTests`
touches no filesystem and spawns no process because dispatch is a decision;
`ProcessSpawnerTests` and `FileSystemWorkspacesTests` do the real thing because
for them the real thing is the subject. When a test fixture starts growing
machinery — writing scripts, polling files, sleeping — that is the design
telling you a seam is missing, not the fixture telling you it needs more code.

**Refusals are named, not phrased.** Error cases carry structured payloads
(`.noSuchBackend(named:configured:)`), never prose to grep. Wording is
rendered separately in `message`. A test that matches a substring tests today's
phrasing; a test that matches a case tests the contract.

**A fault is not a refusal.** `.refused` is the caller's to correct and happens
before any side effect. `.fault` is cowork failing at its own job. Neither is
ever returned as an acknowledgement. `try?` around a collaborator is how this
rule gets broken silently — treat it as a defect on sight.

**Unwritten work fails loudly.** Every named-but-unwritten behaviour calls
`unimplemented()`. An empty body passes, and a passing test for a behaviour
nobody has written is how undone work disappears into a green suite.
*Consequence, deliberately accepted:* the suite is red until a tool is
finished, so "did I break something?" is answered by whether the failure
**count** moved, not by the colour.

**Prove the test bites.** After green, break the production code deliberately
and watch the test fail with a precise message, then revert. This caught the
record-before-spawn ordering being untested by the test that claimed it.

**Test payloads are conspicuous, never destructive.** Injection-shaped strings
all name one canary path (`/tmp/cowork-must-not-exist`), and the test asserts
that path does not exist. If a barrier ever breaks, the suite fails loudly
instead of damaging a machine.

**0 / 1 / many.** Every minting or starting behaviour gets a concurrent case.
It is cheap now and pins statelessness as the type grows.

---

## Verification

- **Xcode MCP only.** `RunAllTests` is the trustworthy signal.
- **`RunSomeTests` can lie on parameterised tests** — it replayed a payload
  that no longer existed in the source. Use it to iterate, never to conclude.
- **A renamed test target leaves a stale scheme reference**, and the whole
  suite then reports *0 tests* — green by absence. After any target rename,
  check the count is what you expect.
- **`.build` is exclusive.** Never run a build while something else is editing
  the same package.

---

## Gates — stop and ask

Everything else is ordinary in-scope work and proceeds without asking.

| Gate | Why it is a gate |
|---|---|
| A behaviour no ADR decides | Implementing it invents the contract by accident. Surface the tension and the recommendation; the ruling lands in the ADR first (`empty task` did) |
| A new type shape or collaborator | Expensive to reverse, and it changes every test downstream |
| An ADR amendment | Canonical decision record; needs the token and its own reviewable commit |
| Anything destructive or outward-facing | Pushes, merges, deletions |
| A question, not a directive | "let's discuss", "are we happy with X", "what should this be" mean **answer only** — no edits |

Two standing constraints: **no delegation to other agents** unless asked by
name, and **no commits** until asked.

---

## Definition of done, per tool

1. Every ADR clause for the tool is a named test, and each one passes or fails
   loudly as `unimplemented()`.
2. The tool's own suite needs no filesystem, no processes, no sleeps.
3. Refusals are enum cases with payloads; faults are distinct from refusals.
4. Each implemented behaviour has been shown red before green, and shown to
   bite after.
5. `uc matrix validate` is clean and the rows mirror the tests.
6. Committed in logical steps and pushed.

A tool is **not** done because its tests are green. Green means the decisions
are right. The vertical slice below is what proves the product works.

---

## The vertical slice

The end of this phase is a real journey through the real binary: an MCP client
adds cowork, calls `dispatch`, and watches the work happen — then `status`,
`output`, and `cancel` on the same dispatch.

Order, cheapest first, each unlocking the next:

1. **`dispatch`** — decisions done; needs the filesystem `DispatchRecords`
   store to be real rather than a spy.
2. **The MCP layer** — `main.swift` translates one tool onto `Dispatcher`.
   Its own suite is one end-to-end test over real stdio; the contract is
   already tested underneath it.
3. **`status`** — reads the record store. First proof the store is real.
4. **`output`** — needs worker output captured, which grows `Spawn`.
5. **`cancel`** — needs the worker to still be reachable, which is the first
   time a dispatch is a live thing rather than a decision.

Steps 4 and 5 hit the station and lifecycle ADRs (017, 018, 022), which are
substantially bigger than everything before them. Expect a gate there.
