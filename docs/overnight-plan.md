# Overnight plan — one vertical slice

**The goal, in one sentence:** an MCP client calls `dispatch`, a real opencode
job runs, and the call comes back saying it succeeded — or, when the job fails,
saying that instead.

That is the whole night. Nothing is built that the sentence does not reach.

Built with `implementation-loop.md`: SCOPE → NAME (sweeping until a pass adds
nothing) → MIRROR → SORT → RED → GREEN → BITE → REVIEW → COMMIT, once per step
below. Each numbered step is one scope, one review, one commit.

---

## Read the legacy first — it already does this

`../cowork` has a working version of every step below. It is a source of truth
alongside the ADRs, not a curiosity: its shapes are earned and its comments
record scars that no amount of reasoning reproduces. The rewrite exists to make
it smaller and clearer, **not** to rediscover it.

The files that matter for this slice, all in `../cowork/Sources/CoworkCore/`:

| File | What it already settles |
|---|---|
| `CliRunner.swift` | The one-shot run: allowlisted env, contained spawn, timeout short-circuit. Its `CliProcessSpawning` protocol is our `Spawner`, and it returns **output + exit status + timedOut + idleExpired** rather than a handle |
| `OneShotDriver.swift` | `Invocation { arguments, stdin, extraEnvironment }` — how a descriptor turns a task into an invocation. This is our step 1, already designed |
| `CliDescriptor.swift` | The config row: `{task}` substitution, `task_delivery`, `verdict` |
| `Verdict.swift` | The rule that turns an exit code into a state — and the harder rule that a worker declaring an error while exiting 0 has **failed** |
| `CliOutcome.swift` | What a finished CLI dispatch is: state, text, diagnostics, transcript. Also the transcript scar: keep the **tail**, because workers echo their own prompt and the failure is at the end |
| `Records.swift` | `DispatchRecord.State` — running, succeeded, failed, cancelled, timedOut, needsInput, blocked |

Take the shapes and the scars. Leave behind everything this slice does not
reach: supervisors, containment, guardians, endpoints, interactive sessions.

The live descriptor for the target backend is already written, in
`~/.cowork/config.toml` under `[cli.opencode]`: executable
`~/.opencode/bin/opencode`, `args = ["run", "{task}"]`, `task_delivery =
"argv"`, `verdict = "exit_code"`.

---

## The two decisions already made

**Dispatch blocks — but still returns an identifier.** The MCP call waits for
the worker before returning; what it returns is the id, and the outcome is read
with `status`, exactly as ADR 016 clause 2 says. So the deviation is *when* the
call returns, never *what*. Written up in `docs/decisions-to-audit.md`. It is
also what makes the legacy `CliProcessSpawning` shape the right one to copy: a
blocking `run(...)` returning everything, with no handle for anything to own
between calls.

This is the foundation, so the shapes are the ones we keep even where the
implementation behind them is a simplification. Going asynchronous later must
move *where the waiting happens* — not the contract, the tests, or the callers.

**Failure is in scope from the start.** Exit zero succeeds, non-zero fails —
same branch as success. A lifecycle with only a happy ending gets built wrong.

---

## The shape it has to fit

```
  MCP layer (cowork)                  CoworkKit
  ──────────────────                  ─────────
  tools/list                          Dispatcher ── decides, then runs
  tools/call dispatch ───────────▶      │
      schema in, result out             ├─▶ Workspaces      resolve the grant
                                        ├─▶ DispatchRecords write .running
                                        ├─▶ Spawner         run, get output+status
                                        ├─▶ Verdict         status → state
                                        └─▶ DispatchRecords settle, once
```

No new collaborators. `Spawner` learns to return what the run produced instead
of nothing; `DispatchRecords` learns to settle. `Verdict` is new but it is a
pure rule with no I/O — the legacy comment explains why it lives in the core
and not inside a backend, and that reasoning holds here.

---

## The slices

Nine scopes, in order. Each is one SCOPE → … → REVIEW → COMMIT pass. The same
list is tracked live in the session task list; this is the durable copy.

Tick a row here **and** mark the session task list done, together, immediately
after the commit — before starting the next scope.

| # | Done | Scope — the one sentence | Blocked by |
|---|---|---|---|
| S1 | ☑ | The invocation a descriptor builds from a task | — |
| S2 | ☑ | The spawner returns what the run produced | S1 |
| S3 | ☑ | Verdict turns an exit status into a state | — |
| S4 | ☑ | The record gains a lifecycle and settles once | — |
| S5 | ☑ | Dispatch runs the work and settles the record | ~~#3~~ answered 2026-08-03 |
| S6 | ☑ | A real filesystem record store | S4 |
| S7 | ☑ | `status` reads a settled record back | S6 |
| S8 | ☐ | The MCP layer exposes `dispatch` and `status` | S5, S7 ☑ — ~~#6~~ answered |
| S9 | ☐ | The real opencode journey, recorded | S8 |
| S10 | ☑ | The rest of the CLI descriptor | ~~S9~~ — taken early, see below |
| S11 | ☑ | Providers parse and resolve, credentials by reference | S10 ☑ |
| S12 | ☑ | Profiles narrow the visible backend set | S11 ☑ |
| S13 | ☑ | The whole file round-trips, nothing silently ignored | S12 ☑ |

S3 and S4 depend on nothing and can be taken whenever the one in front stalls.

**S10–S13 were sequenced after S9, not blocked by it.** S5 is gated on a
decision only the user can make, so the whole slice below it stalls. Rather
than idle, the config milestone was started early: it shares no code with the
merge S5 is waiting for, and the sequencing reason — "after the slice is
proven" — cannot be satisfied while the slice cannot proceed. Recorded here so
the reordering is visible rather than silent.
**S8 is the first point a person can watch the product work.** If the night
reaches it, the night succeeded.

---

## Steps

### S1. The invocation (ADR 007, legacy `OneShotDriver`)

`Configuration.Backend` is a bare command array; opencode needs the task as an
**argument**. Legacy's `Invocation { arguments, stdin, extraEnvironment }` is
the shape: a descriptor turns a task into one of these.

**The config file is carried over; none of the code is.** `examples/config.toml`
is the legacy file verbatim, and it is the format's specification — a public
contract users already have files for, decided by ADRs 004, 005, 007 and 008,
and proven by rows driving four agent CLIs. Parse **its real key names** —
`executable`, `args` containing `{task}`, `task_delivery`, `[env]` — as a
strict subset, so widening later adds fields rather than reshaping anything
built on top. Inventing a smaller private shape now would be a temporary shape
the next five scopes copy.

**Tonight is only the keys this slice needs** — the four above, enough to build
opencode's invocation. Reading the whole file faithfully, every row and every
key, is the extended milestone after S9, not tonight's work. Borrowing the real
names now costs nothing and is what keeps that milestone additive.

Names: `{task}` is replaced as a whole element · a task shaped like a flag or a
shell expression still occupies exactly one element · a descriptor declaring
stdin delivery writes it there instead · a descriptor declaring neither is
refused at load · env entries reach the child · an entry overrides the base
rather than duplicating it · `[cli.opencode]` from the real file builds the
invocation opencode actually needs · a key this slice does not implement is
ignored deliberately, never misread.

Out of scope, named and left red: `workspace_args`, `standing_file`, `isolate`,
`output`, `verdict` as a configurable, providers, profiles, roles — and any
claim that the whole file is understood.

### S2. Spawner returns what the run produced

`spawn` returns `Void`, so nothing can learn how the child ended. It returns
output and exit status instead — legacy's `CliProcessResult`, minus the
containment fields this slice does not reach.

Names: a command exiting zero reports zero · a non-zero exit reports that
status · output is captured, not lost · a command that cannot start still
throws · output larger than the limit keeps its **tail** (legacy scar: workers
echo the prompt, and the failure is at the end).

### S3. `Verdict`: exit status becomes a state

A pure rule, unit-testable without a process. Zero succeeds; non-zero fails
with `exit=N` in the diagnostics.

Names: zero succeeds · non-zero fails and names the status · the diagnostic
identifies the exit rather than guessing a cause. *(Legacy also decides that a
declared error with exit zero is a failure. That needs a declaration channel
this slice does not build — name it, leave it failing.)*

### S4. The record gains a lifecycle (ADR 018, minimal)

`DispatchRecord` is immutable facts; it needs a state and the store needs
`settle`. ADR 018 requires exactly one ending, immutable once committed, so
**settle is at-most-once**: a second attempt returns the first ending.

Names: a written record is running · settling makes it terminal · settling
twice keeps the first ending · a terminal record is never reopened · settling
an unknown identifier is refused rather than inventing a record.

### S5. Dispatch runs and settles

Write `.running`, invoke, run, verdict, settle, return. Refusals and faults
keep their current meaning; a fault is still never an acknowledgement.

Names: a successful job settles succeeded · a failing job settles failed and
carries the status · a job that cannot start settles failed rather than leaving
a record running forever · the record is terminal by the time the call returns.

### S6. A real filesystem record store (ADR 021)

`DispatchRecords` has only a spy behind it, so nothing yet proves a dispatch
survives the process that accepted it. One directory per dispatch, reserved
with exclusive creation, written and synced before it is readable.

Names: exclusive creation, and what happens on collision · durable before
visible · a half-written record is never readable as a whole one · reading back
what was written · a store that cannot write says so · many concurrent writers.

### S7. `status` reads it back

The proof the record is real: written by one instance, read by another.

Names: reports the record for a known identifier · refuses an unknown one by
name · reports the terminal state and diagnostics · is read-only.

### S8. The MCP layer

`main.swift` translates `dispatch` and `status` onto CoworkKit and nothing
else. One end-to-end test drives the built binary over real stdio; the stdio
client for it was deleted in `ccbe2aa` and is recoverable from there.

Names: both tools appear in `tools/list` with declared schemas · a call returns
the outcome · a refusal comes back as an MCP error carrying its own message · a
fault is distinguishable from a refusal · an unknown tool is refused by name.

### S9. The real journey

**The runner is already wired and proven.** `.runner/` (gitignored — it holds a
LAN address and a local key) has an opencode config pointing at the live oMLX
server, and a one-line probe has been run end to end:

```
XDG_CONFIG_HOME=<repo>/.runner/config  ~/.opencode/bin/opencode run "<task>"
   → provider omlx → http://192.168.1.69:8062/v1 → Ornith-1.0-9B-4bit → exit 0
```

The smallest model on purpose: this proves **cowork** works, not the model. If
oMLX is down when S9 runs, say so plainly and fall back to a shell command that
exits 0 and one that exits non-zero — that still proves the machinery, but it
is not the same claim, so do not record it as the opencode journey.


Not a unit test. Configure the real opencode exactly as `[cli.opencode]` does,
dispatch a trivial prompt through the built binary, and watch it come back
succeeded. Then dispatch something that exits non-zero and watch it come back
failed.

Record it as `use-cases` evidence. This is the acceptance gate and the only
thing that proves any of the above.

---

## S10–S13 — the whole config file

Same night, same loop, **after** the slice is proven. S1 reads four keys
because that is all the journey needs; these take the format on properly.

The configuration **file** is settled: `examples/config.toml` is the legacy
file verbatim and it is the specification. The code behind it is written from
scratch like everything else, with the real file as the fixture throughout — if
the parser reads the live config and produces the right invocations, the format
was carried over faithfully however few lines sit behind it.

### S10. The rest of the CLI descriptor

`workspace_args` (`{workspace}` substitution), `standing_file`, `isolate` (var
plus optional seed — owner-only, removed on every exit path), `output`,
`verdict`. Additive: nothing S1 built gets reshaped.

### S11. Providers and credentials by reference

`[provider.*]`: `kind`, `base_url`, `chat_path`, `credential = "env:NAME"`.
Credentials resolve by reference at the last responsible moment (ADR 006) — a
literal secret in config is refused, and a missing reference fails before any
task is disclosed. Live model discovery over HTTP (ADR 008) is named and left
red; so is endpoint dispatch itself.

### S12. Profiles narrow the visible set

ADR 012: global allow-lists a project selects. The visible set is the
deduplicated union of selected members; absent selection means all, explicit
`[]` means none, and selecting never widens. This unblocks the already-named
`refuses a profile-masked backend`.

### S13. The whole file round-trips

Every row, every key. An unknown or unimplemented key is refused or reported,
never quietly dropped — that is the proof the format survived the crossing.
The live `~/.cowork/config.toml` is a second fixture where it exists.

Roles (ADR 013) stay out: they are a tool surface, not config parsing.

---

## Rules for the night

- No pushes, no merges, no deletions outside the worktree. No other agents
  except Sirius for the review step.
- Commit each step as it lands, so the morning has a reviewable trail.
- **Read the legacy implementation for every step before naming its tests.**
- ADR silent, wrong, or self-contradicting → decide, build, write it up in
  `docs/decisions-to-audit.md`.
- A new collaborator or a reshaped type is still a stop: write the question
  down and take the next step that is not blocked.
- Stop at S13. `output`, `cancel`, `send`, `follow_up`, containment and the
  resident station are not tonight.

## Morning

The suite is the report: the red names say what is left. Expect the failing
count down, the passing count up, a short `decisions-to-audit.md`, and one
recorded journey showing a real opencode job dispatched, run, and finished.

S9 is the night's success condition — a working product. S10–S13 are what the
night does with whatever is left after that, and stopping partway through them
is a fine outcome, as long as both lists say exactly where it stopped.
