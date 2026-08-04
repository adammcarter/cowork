# Decisions to audit

Places where an ADR was obviously wrong, silent, or in conflict with another,
and a decision was made anyway so the work could continue. Each entry says what
the ADR says, what was decided instead, and what changes if the audit
disagrees.

Nothing here is settled. An entry either becomes an ADR amendment or gets
reverted.

---

## 1. Dispatch blocks until the work finishes

**Decided:** 2026-08-03, before the first vertical slice.
**Reverted:** 2026-08-04, on activation of the registry. `dispatch` now returns
while the worker is still going, and the owner this entry said would be needed
is the `Registry` — it holds the guardian, enforces the ceiling and decides
every ending. `cancel` and `wait` are served, and the shutdown drain ends what
is still live before the process goes. What is still NOT claimed is the last
paragraph below: a dispatch does not survive its caller's exit, and
`keeps a dispatch alive after its caller exits` stays a loudly failing test.

**What the ADRs say.** ADR 016 clause 2 gives `dispatch(task, backend,
workspace, interactive?) -> id`, and clause 3 requires an opaque identifier to
come back promptly while the work runs elsewhere. The pre-reset acceptance row
`dispatch.start.identifier_returns_while_the_work_runs_elsewhere` says the same
thing: the dispatch is still in flight when the call returns.

**What was decided.** For this slice, the MCP `dispatch` call **blocks** until
the worker exits, then returns. The dispatch is still recorded, still settles
to a terminal state, and is still readable afterwards by `status` — but the
caller waits rather than polling.

**The signature stays the ADR's.** `dispatch` returns the identifier, not the
outcome; the outcome is read with `status`, exactly as clause 2 lays out.
Blocking therefore describes only *when* the call returns, never *what* it
returns. That keeps the deviation to one line of behaviour instead of a shape
every later tool would copy — and makes going asynchronous a change to where
the waiting happens, not a change to the contract, the tests, or the callers.

**Why.** The asynchronous contract only pays for itself once there is something
that outlives the call to own the running worker. That is the resident station
(ADR 029), which is far larger than this slice. Blocking is the honest small
version: it needs no owner, and it makes the first end-to-end journey a thing a
person can watch in one call.

**What changes if the audit disagrees.** The dispatcher returns after the
record is written and hands the running worker to something that waits — that
owner is the seam the blocking version deliberately does not build. Everything
else (descriptor, record lifecycle, at-most-once settle, `status`) is unchanged
either way, which is why this is safe to decide now and revisit later.

**Not claimed meanwhile.** "Keeps a dispatch alive after its caller exits"
(ADR 029) stays a loudly failing test. Blocking must not be allowed to look
like it satisfies that.

---

## 2. `[cli.*].env` holds literal values, not credential references

**Decided:** 2026-08-03, S1. **A review finding I did not take** — recorded
here rather than silently ignored.

**The finding.** Sirius (round 1, S1) read ADR 007 clause 2's "approved
environment references" and judged `Descriptor.environment` wrong for
flattening entries into plain strings, citing the legacy `CliDescriptor` which
"preserves literal-versus-reference semantics and resolves references at
invocation time".

**Why it was not taken.** The two mechanisms are separate keys in the real
config file. `[cli.<name>.env]` carries literals — `OPENCODE_MODEL =
"omlx/Ornith-1.0-9B-4bit"` in the live file is a plain value with nothing to
resolve. Credentials travel on a different key, `credential = "env:NAME"`, on
`[provider.*]` rows, and ADR 006 clause 3 is explicit that those resolve at the
last responsible moment. Modelling `[env]` as possibly-a-reference would invent
a syntax the format does not have, and would put credential resolution inside a
pure data transformation — the opposite of where ADR 006 puts it.

**What would change the answer.** A `[cli.*].env` value in the real file that
is a reference rather than a literal. There is none today. Credential
references arrive with S11, on the key that actually carries them.

---

## 3. RESOLVED — `Spawn` and `Invocation` are the same idea twice

**Raised:** 2026-08-03, S2. **Not decided — this is a gate, deliberately not
walked through unilaterally.**

`Spawn { command, task, workspace }` predates S1. `Invocation { executable,
arguments, stdin, environment }` arrived with it. They describe the same thing
at two stages of the same sentence, and only one of them can survive: the
spawner should take what S1 builds, not a second description of it.

Merging them is a reshaped type, which the loop makes a gate rather than an
interpretation, so S2 changed only the spawner's **return** and left its input
alone. The cost of waiting is small and visible: `Invocation` is currently
built by nothing, and `Spawn` still carries a `task` the invocation has already
placed.

**Recommendation.** `Spawner.run(_ invocation: Invocation, in workspace:
ResolvedWorkspace?)` — `Invocation` is the richer and more honest of the two
(it carries the executable and the environment; `Spawn` carries neither), and
the workspace is a grant rather than part of the invocation. `Spawn` then goes.

**Where it bites if left.** S5 joins the dispatcher to the spawner and will
have to choose then, with more code leaning on whichever is chosen.

**Answered 2026-08-03 by the user: yes.** `Spawner.run(_ invocation:
Invocation, in workspace: ResolvedWorkspace?)` is the seam; `Spawn` is deleted.

Two things the merge exposed, both now fixed: `ProcessSpawner` never set the
child's working directory, so a confined dispatch did not actually start in the
workspace it was granted — the spy tests could not see it. And it wrote the task
to stdin unconditionally, which for an argv-delivery backend means a worker
waiting on input that already had its task. Declared environment entries are now
laid over the inherited environment too, so a row naming a model gets it.
Building the child environment from nothing remains its own scope and its own
loudly failing test.

---

## 4. Illegal transitions are refused but not recorded

**Decided:** 2026-08-03, S4. Found by review, not by me.

**What the ADR says.** ADR 018 clause 13: "Illegal transitions are refused
**and recorded**." Examples it gives include a second terminal publication —
exactly the case S4 implements.

**What was decided.** Refusing is done: a second settle throws, carrying the
ending that already won, and nothing is overwritten. Recording is not. The
refusal reaches the caller and leaves no trace anywhere else.

**Why.** Recording needs somewhere to record *to*. That is the station-written
lifecycle log of ADR 030, which does not exist, and inventing a private place
to put it now would be a shape the next scopes copy before the real one
arrives. The rule that matters for correctness — the first ending is immutable
— is fully enforced; what is missing is the audit trail of the losing claim.

**What changes if the audit disagrees.** The store gains a journal, or the
refusal is emitted to whatever ADR 030 builds. Either way it is additive: no
existing behaviour changes, so waiting costs nothing but the trail.

**Not claimed meanwhile.** Nothing in the code or the matrix says illegal
transitions are recorded. If a use-case row ever claims it, this entry is the
thing that was skipped.

---

## 5. An anthropic provider row with no chat path is buildable and unusable

**Decided:** 2026-08-03, S11. Found by review.

**What the code does.** `Dialect.anthropic` deliberately has no default chat
path (ADR 008 gives the default to the OpenAI shape, so inheriting it would
address the wrong resource). A row on that dialect that omits `chat_path`
therefore ends up with `chatPath == nil` — buildable, and unable to address
anything.

**What was decided.** Nothing refuses it yet, and the placeholder refusal that
was written for it (`Provider.Unusable.noChatPath`) has been **removed** rather
than left declared-and-unthrown. Dead cases in a refusal enum read as covered
ground and are worse than an honest gap.

**Why.** The refusal belongs where the resource is actually addressed — the
scope that builds a request (ADR 009's turn loop), which is excluded here. A
provider value with no path is not wrong on its own; it is only wrong at the
moment something tries to use it.

**What changes if the audit disagrees.** The refusal moves earlier, to
construction or to configuration load (S13), and a row missing a path fails at
parse rather than at first use. Additive either way.

**Not claimed meanwhile.** No test and no matrix row says a pathless provider
is refused.

---

## 6. RESOLVED — `Configuration.Backend` and `Descriptor` are the same idea twice

**Raised:** 2026-08-03, S12. **Not decided — a gate, like #3.**

`Configuration` predates S1: its `Backend` is `{ command: [String] }` and it
loads itself from **JSON**, while the real format is TOML and the real backend
description is `Descriptor` (executable, arguments, delivery, environment,
workspace arguments, standing file, isolation, output, verdict). They are the
same idea at two ages of the project, and `Dispatcher` is built on the older
one.

**Where it bit.** S12 resolves profiles into a visible backend set, and ADR 012
clause 6 says that set must bind `dispatch` — which is what would finally turn
`refuses a profile-masked backend` green. Doing that means giving `Dispatcher`
the visible set, which means reshaping `Configuration`. The loop makes a
reshaped type a gate, so S12 stopped at the pure resolution and the masked
refusal stays a loudly failing named test.

**Recommendation.** `Configuration` becomes the ADR 005 snapshot in earnest —
`backends: [String: Descriptor]`, declared providers, declared profiles, the
project's selection — and loses its JSON `load` to S13's TOML loader.
`Dispatcher` then gains a `maskedBackend(named:visible:)` refusal distinct from
`noSuchBackend`, so a masked backend is refused truthfully without being
offered as an alternative (ADR 011 clause 10).

**Where it bites if left.** S13 parses the whole file into *something*. If that
something is not `Configuration`, the project ends up with two snapshots.

**Answered 2026-08-03 by the user: yes.** The old `Configuration` is deleted and
S13's loader takes its name. There is one snapshot, it reads TOML, and a backend
is a `Descriptor`.

Two refusals came with it, and both say something the dispatcher previously
could not:

- `maskedBackend(named:visible:)` — configured globally, hidden from this
  project by its profiles (ADR 012 clause 6). Distinct from a typo, and the
  alternatives it offers list only what this project can see, so a refusal never
  leaks the existence of a backend somebody deliberately withheld (ADR 011
  clause 10).
- `backendNotRunnable(named:because:)` — in the user's own file, unrunnable by
  this build. Previously answered "no such backend", which had cowork denying
  something the user could see.

That closes the gap left open in #9, and `refuses a profile-masked backend`
is a real passing test rather than a named stub.

---

## 7. "Selecting never widens" is about reach, not about set membership

**Decided:** 2026-08-03, S12. An ADR tension resolved rather than a rule broken.

**What the ADRs say.** ADR 012 clause 4: selecting profiles "narrows the global
set; it never expands it." Clause 8: an exact provider/model selector for a
declared provider "remains statically valid when that model is not currently
discovered and is reported unavailable rather than silently dropped."

**The tension.** Those cannot both be literally true of the *set*. An absent
selection offers what the providers actually answered with, so an undiscovered
model is not in it. A profile naming that model exactly must, by clause 8,
produce an entry for it. So selecting produces a member absent selection does
not — a widening, read naively.

**What was decided.** "Never widens" is a claim about what can be **reached**.
The resolution reports the unavailable entry as clause 8 requires, and the
*available* half of any selection is always a subset of the absent-selection
set. The test says exactly that, including the part that fails the naive
reading, so nobody later mistakes the weaker property for the stronger one.

**What changes if the audit disagrees.** The alternative is dropping
unavailable entries, which loses clause 8's whole point: "the server has not
loaded that model" and "you never configured it" become one indistinguishable
silence.

---

## 8. A key the format has and this build has not grown is reported, not fatal

**Decided:** 2026-08-03, S13.

**What the ADR says.** ADR 005 clause 3: "The schema is closed. Unknown keys …
are errors naming the source file, table, and key. No misspelling is ignored and
no removed field falls through to a default."

**The problem.** `examples/config.toml` is the specification, and it contains
keys this build does not implement: `resume_args`, `continuation_field`,
`declare_args`, `output_field`, `stop_reason_field`,
`prepend_exe_dir_to_path`, and the whole `[cli.*.session]` block. Read
literally, clause 3 makes this build unable to load its own specification.

**What was decided.** Three categories rather than two. A key this build reads
is acted on. A key on an explicit `cliKeysNotYetBuilt` list — the format has it,
this build has not grown it — is accepted and **reported** through
`ConfigurationFile.unimplemented`. Anything else is `unknownKey` and fatal,
exactly as clause 3 demands.

**Why.** Clause 3's target is the *misspelling*: a key nobody meant to write,
silently doing nothing. That danger is fully covered — `exectuable` is refused
by name. A key the format really has is a different thing, and the honest answer
is neither "fail" nor "ignore" but "say so". The list is explicit rather than
permissive precisely so growing the build means deleting a line from it.

**What changes if the audit disagrees.** Either the unbuilt keys become fatal —
and the shipped example config stops loading until every one is implemented — or
`examples/config.toml` is trimmed to what this build reads, which would stop it
being the legacy file verbatim and so stop it being the specification.

**The known limit, named by review.** An accepted-but-unbuilt key is not
type-checked: `resume_args = 7` and `timeout_seconds = "forever"` load. That is
not laziness so much as the honest consequence — validating the type of a key
whose behaviour has not been designed is guessing at it, and a wrong guess
becomes a refusal the user cannot act on. The check arrives with the
implementation. Until then a broken unbuilt key is caught when it is built, not
when it is written.

---

## 9. A row this build cannot run is reported and left out, not fatal

**Decided:** 2026-08-03, S13. Related to #8 but a bigger claim, so recorded
separately.

**The problem.** `[cli.claude]` declares `task_delivery =
"stdin_json_stream_user"` — a real shape the format has, which `Invocation`
cannot carry. Unlike an unbuilt *key*, this makes the whole row unrunnable.

**What was decided.** The row is reported as
`Unimplemented.backend(named:because:)` and left out of `backends`. The file
loads; the other three agents work.

**Why.** Failing the file costs a user their three working agents because of a
fourth they may not even use. Dropping the row silently is worse still.

**Corrected by review.** The first version left the name out of the
configuration entirely, so a dispatch to `claude` would answer "no such
backend" while the row sat in the user's own file — cowork denying something the
user could see. The name is now kept in `unrunnableBackends`, with the reason.
There is still no `Descriptor` for it, because there is genuinely no way to
invoke it; what changed is that the namespace is no longer erased and the
refusal has something true to say.

**Still outstanding.** The dispatcher does not yet read that map, so the better
refusal is available and not wired. That needs `Configuration` reshaped (#6).

**What changes if the audit disagrees.** Loading fails until
`stdin_json_stream_user` is implemented — which is a real position, because a
half-loaded configuration is a configuration the user did not write.

**Not claimed meanwhile.** Nothing says cowork can dispatch to a
stream-json-delivery backend. The row is visible only as a report.

---

## 10. TOML is read by a library, reversing the legacy's deliberate choice

**Decided:** 2026-08-03, S9. **The user's call**, recorded because it overturns
a documented position rather than filling a gap.

**What the legacy says.** `../cowork/Sources/CoworkCore/Toml.swift` opens with
its own reasoning: "the cheapest move in this ecosystem is to add a dependency,
and every dependency is surface area in a tool that runs other agents against a
user's workspace. Config is a handful of tables of strings and string arrays;
that is worth ~80 lines to avoid a supply chain." S13 followed it and wrote a
reader here too.

**What changed.** Review found two real bugs in that reader inside one pass:
escaped quotes inverted every scanner's idea of what was inside a string, and a
table could silently overwrite a scalar. Both are the sort of thing a format's
own implementers fixed years ago. The user's instruction was direct — don't roll
our own — and it is the right call: a hand-written parser for a public format is
a liability whose cost arrives as silent misreadings of a user's configuration.

**What was decided.** `mattt/swift-toml` reads the document;
`CoworkTOML.Value` and everything above it are unchanged, so nothing outside the
reader noticed. The TOML tests now assert only THAT a bad document is refused,
never which case — naming the parser's own errors would pin somebody else's
wording.

**What this costs, stated plainly.** One more dependency in a tool that runs
other agents against a user's workspace, which is exactly what the legacy
comment warned about. That warning was not wrong; it was outweighed.

**What changes if the audit disagrees.** The reader comes back, and with it the
obligation to keep finding bugs like the two above before a user's configuration
does.
