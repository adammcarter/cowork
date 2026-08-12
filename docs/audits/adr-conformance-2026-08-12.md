# ADR conformance audit — cowork-v2

**Commit audited:** `1b013fa` on branch `adr-conformance` (rebased onto current main).
**Date:** 2026-08-12.
**Question asked of every clause:** *Is the decision actually in the code, and what proves it?*
**Method:** 33 parallel per-ADR audits, each required to return a `file:line` **and a verbatim quote**
for every verdict; citations spot-checked by grep; the highest-stakes clauses proved by **breaking the
code and watching the suite** (every mutation reverted — see *Provenance and method* at the end).

---

## The count

**287 numbered clauses judged, across 27 of the 33 ADRs.** All 33 records plus `V1-SCOPE.md` have a
verdict in the table below; the six whose per-clause audit did not return in time are judged from
direct measurement instead, and are excluded from these counts. **The counts are a floor.**

| Verdict | Clauses | Share |
|---|---:|---:|
| **HONOURED** — implemented, **and** a named test fails if it breaks | **129** | 45% |
| **UNPROVEN** — implemented, but nothing would catch a regression | **38** | 13% |
| **VIOLATED** — the code does what the ADR forbids, or omits what it requires | **42** | 15% |
| **NOT BUILT** — decision taken, no code exists | **78** | 27% |

**More than half the ADR set — 55% of clauses — is not honoured.** The single largest block is
NOT BUILT, and it is concentrated: ADRs 013, 028, 029 and 030 are unbuilt almost in their entirety.

> **A note on the HONOURED column.** It is a strict count: a clause is HONOURED only where a test was
> named that would fail if the clause broke. Where the code looked right but no test pinned it, the
> verdict is UNPROVEN. That distinction is the whole point of this audit, and it moves real weight —
> an earlier pass over the previous commit put UNPROVEN at 7%; measuring it strictly puts it at 13%.

---

## One screen: every ADR

| ADR | Subject | Verdict | One-line reason |
|---|---|---|---|
| 000 | Truthful dispatch | UNPROVEN | Prohibitions hold; but roles are unbuilt and the "resident service" it says ships does not exist |
| 001 | Evidence and truth model | **HONOURED** | Verdict strength and provenance are real and journey-pinned. One of the two strongest records |
| 002 | Local threat model | UNPROVEN | Honest about its limits; clause 1 describes station controls that are absent |
| 003 | Transport and protocol | **VIOLATED** | **Continuation handles ARE returned by `status`**, which clause 8 forbids; no snapshot digest |
| 004 | Config authority by origin | UNPROVEN | Parse-level boundary is real, but the server never loads a project file, so it is unexercised |
| 005 | Immutable config snapshot | **VIOLATED** | Strict-parse core is strong; **no snapshot digest on the record**; no project file read |
| 006 | Credentials and environments | **VIOLATED** | **No credential redaction exists anywhere** (c7 NOT BUILT), and four ADRs depend on it |
| 007 | CLI descriptors | **VIOLATED** | Argv safety excellent; no exec trampoline, no pre-`exec` executable identity re-check |
| 008 | Endpoint providers | **VIOLATED** | **User-info URLs are accepted, not refused**; HTTP never reported as insecure |
| 009 | Endpoint relay | **VIOLATED** | Faithful one-shot relay; tool-call continuation and interactive messaging unbuilt |
| 010 | Endpoint tool authority | NOT BUILT | No endpoint tool registry — endpoints get *no* tools at all (a stricter posture, not the decided one) |
| 011 | Capability provenance | **VIOLATED** | Provenance discipline is real; six of eight required capability facts are absent; no profile filter |
| 012 | Project profiles | UNPROVEN | Set algebra is correct and unreachable — the shipped binary never sets a selection |
| 013 | Roles as tools | **NOT BUILT** | No `Role` type, no role tool, no slots, no rendering, anywhere in `Sources/` |
| 014 | Workspace authority | UNPROVEN | CLI grant handling strong and tested; the whole endpoint file-tool design (c5–c8) is absent |
| 015 | Ownership and lineage | **VIOLATED** | `parent`/`root` landed today and are pinned; `list` scoping and station contexts absent |
| 016 | MCP tool contract | **VIOLATED** | **Twelve tools served, not ten**; `list` has no `scope`; signatures drifted |
| 017 | Live management via station | NOT BUILT | Written against a station that does not exist |
| 018 | Lifecycle and ending races | **HONOURED** | **The strongest record in the set.** 17 clauses, deep race coverage |
| 019 | Execution bounds | **VIOLATED** | Three of six declared bounds are missing: `idle`, `max_tool_turns`, `cpu` |
| 020 | Output retention | **VIOLATED** | Byte fidelity excellent; written for an "entry" model the code does not have |
| 021 | Durable persistence | **VIOLATED** | Durability real and well-tested; five clauses describe a station that is not there |
| 022 | Process containment | **HONOURED** | Containment genuinely strong — proved by mutation (see below). Guardian-as-process unbuilt |
| 023 | Swift implementation | UNPROVEN | One package, stdio MCP, direct POSIX — all true, largely unguarded by tests |
| 024 | Prebuilt binary distribution | **VIOLATED** | **No CI, no release, no signing.** The only installer compiles from source |
| 025 | Standing instructions | **VIOLATED** | Verbatim delivery strong; `follow_up` cannot accept `standing` at all |
| 026 | Worker-declared early stop | UNPROVEN | Works via a sealed file, not the tool call the ADR names; no capability reporting |
| 027 | Worktree provisioning | **HONOURED** | Strong. The teardown gate covers all six terminal states |
| 028 | Reader commands | **NOT BUILT** | **`cowork watch` and `cowork timeline` do not exist.** Only `monitor` ships |
| 029 | Resident station | **NOT BUILT** | **The single largest gap. None of it is built** — see the clause table below |
| 030 | Station lifecycle log | **NOT BUILT** | No lifecycle log, no station writer, no readers |
| 031 | Conversation tool names | **VIOLATED** | `send`→`reply` landed; **`follow_up`→`resume` never did** |
| 032 | Credential file | **HONOURED** | **The best-conformed record in the set** — proved by mutation (see below) |
| — | `V1-SCOPE.md` | **VIOLATED** | Claims five features "ship today"; two of them (roles, reader commands) do not exist |

---

## ADR 029 — the resident station, clause by clause

This table is the input to the next build, so it is given in full. **Measured today against `1b013fa`.**
Every probe below returned **zero files** in `Sources/`: `singleton lock`, `LaunchAgent`, `loopback`,
`127.0.0.1`, `connect --stdio`, `Origin`, `death pipe`. There is no HTTP listener of any kind —
`NWListener`, `bind(`, `listen(`, `socket(` all return nothing.

| # | Clause | Verdict | What is actually there |
|---|---|---|---|
| 1 | One station per user, singleton lock, epoch + birthmark | NOT BUILT | Only ADR 018's per-process lease. `Ownership.swift:25` `public static func minted() -> Epoch` mints a *unique* epoch per process, so every process is its own writer. A journey pins the opposite: `TwoStationsShareOneCeilingJourney` |
| 2 | `launchd` owns lifecycle; per-user LaunchAgent; graceful `SIGTERM` | NOT BUILT | `launchd` appears once, in a comment about worker environments (`ChildEnvironment.swift:76`). No LaunchAgent, no signal handler |
| 3 | Station is the sole authority | NOT BUILT | Authority is per process; each stdio server commits under its own epoch |
| 4 | Guardian **process** per dispatch, owning no authority | NOT BUILT | `Guardian.swift:167` `public actor Guardian` — an actor **inside** the orchestrator process, built per dispatch by that same process. No death pipe, no station channel |
| 5 | Observations flow up; station commits and acknowledges | NOT BUILT | The only `journal` is the worker's per-turn results file (`Guardian.swift:198`), read in-process by the guardian that settles the dispatch |
| 6 | Station death contained; replay by next station | NOT BUILT | A dead owner's work is settled `cancelled` with `containment: unchecked` (`Ownership.swift:330`). Loss, not containment; no replay |
| 7 | Explicit project contexts, never inferred | NOT BUILT | One global config per process. A project parser exists with **no caller in `Sources/`**; project-declared providers are refused as unbuilt |
| 8 | Client identity as a cowork capability, credential per request | NOT BUILT | No client identity, no credential, no admission — stdio has no such concept |
| 9 | Top-level dispatch survives client disconnection | **VIOLATED** | The opposite is implemented *and tested*: `Registry.swift:936` `//: @use-case:dispatch.lifecycle.cowork_leaving_takes_every_worker_with_it`, pinned by `LeavingTakesEveryWorkerJourney`. Also pinned red by the deliberate marker `keeps a dispatch alive after its caller exits` |
| 10 | Worker-created dispatch bounded by parent capability | NOT BUILT | No station-issued capability exists. Lineage landed today, but it authorises nothing (correctly — ADR 015 c8) |
| 11 | Live work does not survive a station epoch | UNPROVEN | True today, but vacuously — there is no station and no drain |
| 12 | Loopback only; validates `Origin`; requires credential | NOT BUILT | **Zero** occurrences of `Origin`, `127.0.0.1`, or any listener API in `Sources/` |
| 13 | `cowork connect --stdio` stateless bridge | NOT BUILT | The only subcommand is `monitor` (`main.swift:6` `if commandArguments.first == "monitor"`) |
| 14 | Compatibility checked, never assumed | NOT BUILT | No protocol/store/build version surface exists |
| 15 | Peer leader election refused | HONOURED (vacuously) | Nothing elects anything |

**Summary: 13 NOT BUILT, 1 VIOLATED, 1 vacuous.** Cowork today is the multi-process stdio topology
that ADR 029 was written to replace, and clause 9 is not merely absent — the build implements,
documents and tests its exact inverse.

---

## Clauses not honoured — evidence

Only the load-bearing ones are quoted here; each per-ADR audit carries the rest.

### ADR 006 c7 — there is no credential redaction anywhere *(NOT BUILT)*

> *"Before cowork persists a record, diagnostic, or retained transcript entry, it replaces an exact
> occurrence of a credential value it resolved with an explicit redaction marker."*

No redactor exists. `rg -i 'redact' Sources/` returns **only comments** plus one unrelated helper:

```
Sources/CoworkKit/Capabilities.swift:503:    static func redacted(_ baseURL: String) -> String? {
```

— which trims a URL to scheme/host/port for *display*, serving ADR 008 c6, not this clause. The
remaining four matches are prose. The test suite already assumes the missing component exists:

```
Tests/CoworkTests/ADeclarationIsReadUnderABoundJourney.swift:114:
  // field is a worker's payload arriving by a route the output redactor
  // never sees.
```

**There is no output redactor.** Concretely: a CLI row with a credential whose worker echoes its own
environment writes the resolved secret into the retained transcript, and nothing filters it before
persistence. **Four ADRs defer their redaction to this clause and all four inherit the gap** —
ADR 020 c10, ADR 025 c10, ADR 028 c8, ADR 030 c4.

### ADR 003 c8 / ADR 016 c2 — continuation handles are returned by `status` *(VIOLATED)*

> *"Continuation handles are opaque private state: they are stored in protected dispatch data,
> **never returned by `status` or `output`**."* — ADR 003 c8
> *"Private continuation handles are never returned."* — ADR 016 c2, the `output` row

The handle values are rendered straight into status output:

```
Sources/CoworkKit/Status.swift:497:  lines.append("continuation-handle-sent: \(Self.oneLine(attempt.handleSent))")
Sources/CoworkKit/Status.swift:501:  lines.append("continuation-handle-returned: \(Self.oneLine(returned ?? "none"))")
```

These are the handle bytes, folded to one line — not metadata about them. The surrounding comment
shows the exposure is deliberate: *"The handle that came back to THIS dispatch, whoever it was for."*

### ADR 008 c6 — user-info URLs are accepted, not refused *(VIOLATED)*

> *"**URLs contain no secrets.** User-info components and credential query parameters are refused."*

`Sources/CoworkKit/Provider.swift` contains no user-info check. The suite demonstrates the acceptance:

```
Tests/CoworkTests/NothingTheEndpointWroteComesBackOutJourney.swift:88:
  let planted = "http://someone:\(Self.urlSecret)@127.0.0.1:\(endpoint.port)"
              + "/v1/private?key=\(Self.urlSecret)#frag"
```

This configuration **loads and is dispatched to**. The build redacts it for display; the clause
requires refusing it. The secret still travels in the URL and still sits in the config file.

### ADR 016 c12 / ADR 031 — twelve tools, and `resume` never landed *(VIOLATED)*

> *"The ten tools stay ten... A feature earning a public tool is a change to this clause, not a
> consequence of shipping it."* — ADR 016 c12

Twelve are served (`Sources/Cowork/main.swift:1459-1470`): `dispatch`, `status`, `list`,
`capabilities`, **`catalogue`**, **`hands`**, `cancel`, `wait`, `reply`, `finish`, `output`,
**`follow_up`**. No ADR authorises `catalogue` or `hands`.

The drift is recorded *in the test suite itself*: three journey files — `TheTenthTool…`,
`TheEleventhTool…`, `TheTwelfthToolIsServedWithADeclaredSchemaJourney` — now all assert
`#expect(listed.toolNames.count == 12`. The count went 10→11→12 and each addition rewrote the
earlier journey's assertion rather than amending clause 12.

ADR 031 is half-done: `send`→`reply` landed; `follow_up`→`resume` did not. `follow_up` is still
served under its old name, which clause 4 (*"The old names are removed, not aliased"*) forbids.

### `V1-SCOPE.md` — claims features that do not exist *(VIOLATED)*

> *"These five ship today, each with source and passing acceptance coverage."*

Two of the five do not exist. **The reader commands** (ADR 028): `rg -w watch` and `rg -w timeline`
over `Sources/` are both empty; the only subcommand is `monitor` (`main.swift:6`). **Roles**, listed
under *Secondary features* as *"named task templates that appear as their own tools"*: there is no
`Role` type and no role tool anywhere — the only `role` match in `Sources/` is
`EndpointRelay.swift:565` `return .violation("message_role_is_not_assistant")`, an HTTP transcript check.

---

## Where two ADRs contradict each other

Nobody had looked at this. Four real conflicts, and one apparent conflict that resolves.

1. **ADR 016 c12 vs. the shipped tool count, via ADR 025 c8, 026 c4, 027 c10, 028 c3, 031 c3, 024 c8.**
   Six separate records assert a ten-tool core. Twelve are served. This is one drift with six
   dependants, not six independent defects — fixing it means amending clause 12 *or* removing two tools.

2. **ADR 029 c9 vs. ADR 022 c2 (as amended) vs. the build.** ADR 029 c9 says a top-level dispatch
   survives its client; ADR 022 c2 was rewritten to agree. The build implements the superseded rule
   and pins it with `LeavingTakesEveryWorkerJourney`. **The accepted decision and the tested
   behaviour are exact opposites.**

3. **ADR 021's filename vs. its own content.** The file is
   `021-persist-dispatch-state-on-the-filesystem-without-a-daemon.md`, while ADR 029 — which the
   record now cites throughout — installs precisely the resident daemon the filename refuses. The
   title inside the file has already been changed to *"Persist dispatch state durably on the
   filesystem"*; the filename was left behind and still states a decision the set has reversed.

4. **ADR 032 c13 cites a record that does not exist.** It refers to
   `[ADR 005](005-read-configuration-once-before-serving.md)`. The real file is
   `005-load-configuration-as-a-strict-immutable-snapshot.md`. A dangling cross-reference in the
   clause that decides whether cowork refuses to serve at all.

5. **Apparent, but resolved: ADR 015 c10 vs. ADR 018 c15.** ADR 015 c10 says *"No decision to kill,
   refuse, or grant may read `owner`"*; ADR 018 c15 requires refusing cancellation on a record whose
   owner is alive. These read as opposites, and the code resolves them correctly: authority comes
   from **acquiring the advisory lock**, not from reading the field —
   `Ownership.swift:48` *"only after **successfully acquiring** that lock… acquisition is the
   liveness proof."* ADR 015 c10 explicitly permits deriving authority from *process lifetime*.
   **Not a defect.** Recorded because it looks like one and will be re-raised otherwise.

---

## The fix list, ranked by what a wrong answer costs a user

1. **Credential redaction does not exist. (ADR 006 c7, NOT BUILT — four dependants.)**
   Cost: **silent secret disclosure.** A worker that echoes its environment writes a live API key into
   a retained transcript that `output` then serves back. Nothing warns, and the damage is not
   recoverable once the transcript exists. Everything else on this list costs correctness; this one
   costs the user's keys.

2. **`status` returns continuation handles. (ADR 003 c8, ADR 016 c2, VIOLATED.)**
   Cost: **private state leaks to every caller of a read-only tool.** Two records call these bytes
   protected; a resumable session token is disclosed to anyone who can call `status`.

3. **User-info URLs are accepted rather than refused. (ADR 008 c6, VIOLATED.)**
   Cost: **credentials in a config file and on the wire**, in the one place ADR 006 exists to prevent.
   The build's display-redaction makes the exposure *less visible* without making it smaller.

4. **The station is unbuilt, and ADR 029 c9's inverse is tested. (ADRs 029, 030, 017, 021, 022.)**
   Cost: the largest block of unbuilt work in the set, and the one actively pinned in the wrong
   direction. Every day the suite asserts `cowork_leaving_takes_every_worker_with_it`, that behaviour
   gets more expensive to reverse. **Fix the test's direction before building the station**, or the
   build will be fighting its own acceptance suite.

5. **Twelve tools, and `resume` never landed. (ADR 016 c12, ADR 031, VIOLATED.)**
   Cost: the published contract is wrong in the tool list itself — the first thing a calling model
   reads. ADR 031's whole argument was that a name which must be looked up will sometimes be chosen
   wrongly; half-applying it leaves exactly that cost in place. Cheap to fix, and cheapest now.

6. **Three of six execution bounds are missing. (ADR 019 c1, VIOLATED.)**
   Cost: a runaway is bounded only by total wall time. Measured by file count across `Sources/` and
   `Tests/`: `max_tool_turns` **0 and 0**, `cpu_seconds` **0 and 0** — neither exists at all;
   `idle_seconds` appears in one source file and **no test**. `ExecutionBound` carries two fields,
   `total` and `grace` (`ExecutionBound.swift:15,21`), not six bounds. Only `timeout_seconds` is
   genuinely enforced and covered (105 test files). ADR 009 c11 and ADR 010 c9 both route their
   endpoint-loop safety through `max_tool_turns`, so both inherit this gap.

7. **`V1-SCOPE.md` claims two features that do not exist.**
   Cost: it is the product boundary every other record defers to. A boundary document that
   misdescribes what ships makes every scope argument downstream unreliable.

---

## What was proved by breaking it

Three of the highest-stakes clauses were tested by mutating the code, running the full suite, and
reverting. This separates *"the code looks right"* from *"something fails if it breaks."*

| Mutation | Clause | Result | Verdict |
|---|---|---|---|
| `st_mode & 0o077 == 0` → `& 0o000` (accept a group/world-readable credential file) | ADR 032 c11 | **14 issues**, naming `ASourceFaultIsNeverAnAbsentCredentialJourney` for `groupReadable`, `worldReadable`, `groupWritable`, plus two preflight journeys | **HONOURED** |
| Remove `POSIX_SPAWN_CLOEXEC_DEFAULT` (child inherits every descriptor) | ADR 022 c4 | **61 issues**, *and the suite deadlocked* — a pipe whose write end a descendant holds never reaches EOF, which is the exact failure the clause describes | **HONOURED** |
| `guard ending.isTerminal, !isTerminal` → drop `!isTerminal` (a committed ending can be overwritten) | ADR 018 c5 | **Inconclusive.** The 750-test journey suite *passed*; two extra unit failures appeared, one of them a wall-clock assertion (`elapsed < .seconds(10)`) on a machine under load average 10–12 | **see note** |

**The ADR 018 c5 result is reported as inconclusive rather than as a gap.** The machine was running
three other agents' test worktrees throughout, which inflates timing-sensitive assertions; one
genuine-looking failure (`the survey for one dispatch does not touch its neighbour`) may or may not be
the mutation's doing. It needs one re-run on a quiet machine before anyone acts on it. Calling it
UNPROVEN on this evidence would be the same error this audit exists to prevent.

---

## Provenance and method

- **33 parallel per-ADR audits**, one worker per ADR, each given the ADR text and required to return
  `file:line` **plus a verbatim quote** for every verdict, with the explicit licence to contradict the
  brief.
- **Twenty-seven of the thirty-three returned complete clause tables.** Six — ADRs 008, 017, 019, 021,
  027 and 032 — did not return within their bound, twice, on a machine running three other agents'
  test worktrees at load average 10–12. **Their rows in the table above therefore rest on direct
  measurement by hand, not on a worker's report**, and the clause counts are drawn from the 27
  complete tables only. Specifically: ADR 008 c6 (the user-info URL) is quoted from the source and the
  planted test above; ADR 019 c1 is the file-count measurement above; ADR 032 c11 is the mutation
  result above; ADRs 017 and 021 turn on the station, whose total absence is measured in the ADR 029
  table; ADR 027's gate was read directly — `WorkspaceTeardown.swift:23`
  `public static let defaultEndings: Set<DispatchState> = [.succeeded]`, with six dedicated test files
  and two journeys. **The 287-clause count is thus a floor, not a total**: the six unreturned records
  hold roughly 90 further clauses.
- **Citations were spot-checked by grep**, as the audit's own evidence rule demands. Four checks on
  the first handback (`DispatchToolTests.swift:120`, `TheEleventhTool…:51`, `main.swift:621`,
  `DispatchID.swift:8`) all matched exactly. The strongest claims on this page — the redaction gap,
  the continuation-handle leak, the twelve tools, the user-info URL, the whole ADR 029 table, the
  absent role and reader machinery — were **re-measured by hand** and are not taken on a worker's word.
- **Suite baseline at `1b013fa`: 1462 tests across two targets** — `CoworkTests` 750 in 204 suites,
  `CoworkKitTests` 712 in 81 suites. **Three failures, none of them breakage:** two are deliberate
  `unimplemented()` markers (`Unimplemented.swift` — *"a passing test for a behaviour nobody has
  written is how undone work disappears into a green suite"*), and one,
  `StandingRidesEveryEndpointRequestJourney`, is **flaky, not broken** — it fails under full-suite
  load and passes in isolation in 0.78s. It is not a standing-delivery defect.
- **Read-only.** `Sources/` and `Tests/` are byte-identical to `1b013fa`: `git diff HEAD -- Sources Tests`
  is empty. Every mutation above was reverted, including one wedged run that had to be killed by hand.
- A previous audit of the **earlier** commit `34ea6e0` existed at this path. Its findings were checked
  against independent measurement and held up on every point tested; this document supersedes it,
  re-measured against `1b013fa` — which matters most for **ADR 015**, whose lineage work landed after
  that commit and whose row is correspondingly changed.
