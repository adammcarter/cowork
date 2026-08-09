# The model belongs to the dispatch, not to the row

**Status:** v6 — FINAL. Five rounds of adversarial review, the agreed ceiling.
(`docs/superpowers/reviews/adversarial-findings-model-in-dispatch-v{1..5}.md`)
**Date:** 2026-08-09

## The problem, in the user's own words

> "yuck im not a fan of these 'one entry per model' in the config.toml"

A CLI backend today can only run one model, because the model is baked into the
row's `args`. Naming a second model means copying the row. The user's machine
has reached the end of that: seven near-identical `[cli.zen-*]` rows differing
only in a `-m` value, three `[cli.omlx-*]` rows the same, and four `[cli.codex-*]`
rows differing on model AND reasoning effort.

An ENDPOINT backend has never had this problem. `nvidia/meta/llama-3.1-8b-instruct`
names the provider and the model separately, at dispatch time, and one
`[provider.nvidia]` row serves every model NVIDIA offers.

```
  ENDPOINTS ALREADY WORK THIS WAY        CLI ROWS DO NOT
  ───────────────────────────────        ───────────────
  [provider.nvidia]                      [cli.zen-big-pickle]
     ↑ one row, every model                 [cli.zen-ling-3-tiny]
                                            [cli.zen-mimo-v2-5]
  dispatch nvidia/<anything>                [cli.zen-longcat-2]     ← one row
                                            [cli.zen-laguna-s-2-1]     per model
                                            [cli.zen-deepseek-v4-flash]
                                            [cli.zen-nemotron-3-ultra]
```

## What this slice delivers

**A `model_args` array for CLI rows, and `provider/model` dispatch that resolves
to a CLI backend.** Nothing else.

```
  [cli.zen]
  executable = "/opt/homebrew/bin/opencode"
  args       = ["run", "{task}"]
  model_args = ["-m", "opencode/{model}"]

    dispatch  backend: zen/big-pickle          → opencode run … -m opencode/big-pickle
    dispatch  backend: zen/ling-3.0-tiny-free  → opencode run … -m opencode/ling-3.0-tiny-free
```

Seven rows become one. The user's three `omlx-*` rows become one. Codex's four
become two — model moves to the dispatch, reasoning effort stays a row property,
because effort is not a model and pretending otherwise is how a second axis gets
smuggled into a name.

## Explicitly OUT of scope, and why

**Model discovery.** All three harnesses can enumerate — `GET /v1/models`,
`opencode models`, `codex debug models` — and cowork will do none of it. Knowing
that codex lists models one way and opencode another is per-agent knowledge, and
this repo's oldest invariant is that cowork cannot recognise an agent so it can
never mis-recognise one. Discovery would have to be DECLARED in the row (a
command, and where the ids sit in its output), which is new config surface and a
separate decision. **Decided with the user, 2026-08-09.**

**An `{effort}` token.** Would collapse codex to one row. Same reasoning: it is a
second axis and it can land separately. **Decided with the user, 2026-08-09.**

**Validating the model name.** Cowork substitutes what it is given. A wrong name
fails at the worker, in the worker's own words, and cowork reports that failure
honestly. There is no list to go stale and no way for cowork to refuse a model
that actually works. **Decided with the user, 2026-08-09.**

## Spike findings — measured, 2026-08-09

```
  ✔ opencode takes a model id with dots, spaces AND a slash as ONE argv
    element. `omlx/Qwen3.6 35B A3B 8bit` and `opencode/ling-3.0-tiny-free`
    both dispatched and answered through the real cowork binary.

  ✔ ModelBackend already splits on the FIRST slash only, so a model whose
    own name carries a slash survives: `nvidia/meta/llama-3.1-8b-instruct`
    is provider `nvidia`, model `meta/llama-3.1-8b-instruct`.

  ✔ codex takes `-m <MODEL>`; effort is a separate `-c` override, which is
    why effort stays a row property in this slice.

  ⚠ A DISPATCH TO A BARE ROW NAME LAUNCHES TODAY WITH THE TOKEN LITERAL.
    Measured: `[cli.zen]` with `{model}` in args, dispatched as `zen`,
    SPAWNED — and the worker was handed `-m opencode/{model}` verbatim.
    Nothing refuses it. This is the `{standing_file}` hazard in reverse and
    it is the single most important refusal this slice must add.

  ⚠ `zen/big-pickle` is refused today as `no such backend`, which is correct
    for a build that has no such feature and becomes wrong the moment it does.

  ⚠ `{model}` CANNOT BE SUBSTITUTED WHERE `{task}` IS. Read from the source:
    `Invocation.building` substitutes `{task}` inside the delivery switch,
    and the `stdin_raw` branch takes the argv EXACTLY AS DECLARED — "the task
    has already been delivered, and substituting it here too would send it
    twice". Codex is a `stdin_raw` row. A `{model}` substituted in the argv
    branch would therefore be silently skipped for exactly the backend the
    user most wants it for. Model substitution belongs OUTSIDE the switch,
    applied to the argv whichever way the task travels.
```

## Resolution produces a TYPED ROUTE, and the refusals judge the route

v1 wrote the refusals as rules about a dispatch string. Round 1 showed that is
where they go wrong: `[cli."zen/big-pickle"]` is a legal row name, it wins on the
exact-name path, and it carries NO dispatch-time model even though the string it
was named by contains a slash. An implementation that reads "contains a slash" as
"a model was supplied" would inject `big-pickle` into a row the user named whole.

So resolution answers with one of three routes, and everything downstream reads
the route rather than re-reading the name:

```
  exactCLI (row, model: nil)     the name matched a row, whole. never a model.
  provider (row, model: x)       [provider.*], as today
  modelCLI (row, model: x)       NEW — [cli.*] that declares model_args
```

The two refusals then apply to a **selected CLI route**, and never to a string:

| | Situation | Must | Why |
|---|---|---|---|
| 1 | route is CLI, row declares `model_args`, `model == nil` | **refuse** | measured: the token reaches the worker verbatim |
| 2 | route is CLI, row declares no `model_args`, `model != nil` | **refuse** | the model would be silently dropped and the wrong one would run |

Refusal 2 must not fire on a **provider** route that happens to share a prefix
with a static CLI row: `[provider.zen]` beside a `model_args`-free `[cli.zen]` is
an ordinary, working endpoint dispatch and stays one.

Neither can be a warning. A dispatch that names a model and gets a different one
is exactly the class of bug this repo's verdict-strength rule exists to prevent:
cowork would be stating something it had not established.

## The model gets its OWN argument array — `model_args`

This is the biggest change between v3 and v4, and round 3 forced it by breaking
the rule v3 had. v2 and v3 said a row is model-aware iff `{model}` appears in its
`args`. Round 3 showed that is a **silent** upgrade hazard, not a loud one:

```
  a legacy [cli.generator] whose args already contain the literal text {model}
        │
        ├── BEFORE:  generator/anything  →  refused, no such backend
        └── AFTER:   generator/anything  →  LAUNCHES, "anything" substituted
                                            a namespace nobody opted into
```

v3 claimed the hazard failed loudly. It does for a bare dispatch and it does not
for a qualified one, so the claim was wrong and the decline that rested on it was
wrong with it.

The fix is not an escape grammar — it is the shape this repo already uses four
times. The model gets its own array, exactly like the workspace, the handle and
the standing carrier:

```toml
  [cli.zen]
  executable = "/opt/homebrew/bin/opencode"
  args       = ["run", "{task}"]
  model_args = ["-m", "opencode/{model}"]
```

Everything falls out of that one decision:

| | Consequence |
|---|---|
| **Model-awareness is DECLARED** | the presence of `model_args`, not a token sighted somewhere. A legacy row with a literal `{model}` in `args` is not model-aware and `generator/anything` stays refused |
| **No escape grammar needed** | the round-2 finding it answered cannot arise; `{model}` in `args` is now just text |
| **Load-time refusal, with precedent** | `model_args` that names no `{model}` is refused at load, exactly as `resume_args` naming no `{resume}` and `standing_args` naming no `{standing_file}` already are |
| **The token-anywhere question dissolves** | there is one surface and it is unambiguous |
| **Ordering is already decided** | the conditional arrays append in a defined order after `args`; `model_args` joins that order and the order is part of the contract, because "ordering is observable to a real agent" |

`{model}` is meaningful in `model_args` and nowhere else. It is not accepted in
`args`, `workspace_args`, `resume_args`, `standing_args` or `standing_file`.

### Where it lands among the other conditional arrays — decided, not left open

Both the red author and the review flagged that v4 called ordering "part of the
contract" and then never stated it. It is stated here, and the reason is the same
one the existing order carries: **ordering is observable to a real agent, so
leaving it to whoever writes the launch would make two builds two products.**

```
  args                 the row's own, task substituted if delivery is argv
  ├─ model_args        FIRST of the conditionals — the model is a property of
  │                    WHICH WORKER RUNS, not of where it runs or what it may read
  ├─ workspace_args    only when there is a workspace
  ├─ resume_args       only when there is a handle
  └─ standing_args     only when there is a carrier
```

`model_args` goes first because a harness that cares about flag order at all
cares about the model flag most — it selects the program's behaviour, where the
other three qualify a run whose model is already chosen. The three that follow
keep the order they already have, unchanged.

### Where it lands in the argv, measured

`model_args` appends after `args`, which puts the model flag AFTER a positional
task on an argv row. That is the one thing about this shape that could have been
quietly wrong, so it was run rather than assumed:

```
  MEASURED 2026-08-09, real opencode, real answer:
      opencode run "What is 17*23? Number only." -m opencode/ling-3.0-tiny-free
      → 391
```

A flag after the positional is accepted. Codex and grok are unaffected — codex
takes its task on stdin so its argv has no positional at all, and grok's task is
already a flag value.

### A session block and `model_args` together are refused at LOAD

Read from the source rather than guessed at. `SessionSelection` is `driver` plus
bounds and "holds no grammar, by construction rather than by review" — an
interactive dispatch launches through a REVIEWED DRIVER, and the row's own argv
arrays are not what that driver runs.

So a model-aware row with a `[cli.*.session]` block would take a model on the
interactive path and have nowhere to put it. Silently dropping it there is
failure-mode 1 wearing a different hat, and inventing a way to thread it into a
driver is a different slice with its own review.

**Refused at load**, therefore, and said plainly: a messageable model-CLI worker
is not built. Every row this slice is actually for — `zen`, `omlx`, `codex` —
is one-shot, so nothing the user asked for is lost.

## The collision is refused at LOAD, not resolved by precedence

`[provider.zen]` and a `model_args`-bearing `[cli.zen]` both claim `zen/big-pickle`
completely, and nothing in that string says which the caller meant. v1 proposed
provider-first. Round 1 killed it, and the argument that killed it is the one v1
did not see:

```
  a user has a WORKING model-aware [cli.zen] and dispatches zen/big-pickle
        │
        └── later adds [provider.zen] for something unrelated
                │
                └── the SAME dispatch now goes somewhere else, silently
```

Precedence cannot be right in either direction — provider-first makes the CLI
route permanently unreachable, CLI-first retargets an already-valid endpoint
dispatch. So the collision is not resolved; it is **refused at configuration
load**, alongside `resume_args` that names no `{resume}` and `standing_args` that
names no `{standing_file}` — both already load-time refusals in this build, for
the same reason: a row whose meaning cannot be established should never reach a
launch.

A `model_args`-free `[cli.zen]` beside `[provider.zen]` is NOT a collision and keeps
working exactly as today. Only model-awareness creates the second claimant.

## Rendering is one pass over an immutable template

Round 1's sharpest finding, and it is about a hazard v1 created rather than
inherited. `{standing_file}` is already substring-substituted, and `{model}` must
be too — `["-m", "opencode/{model}"]` is the whole point and a whole-element
token cannot express it. Substring substitution does not endanger the argv array
(replacing bytes inside one element cannot produce a second element), but it does
make **substitution ORDER observable**:

```
  args = ["{model}"]        and a caller dispatches the model  {task}
        │
        ├─ model substituted first  → the element IS now "{task}"
        └─ task pass runs next      → the worker gets the TASK, not the model
```

So the contract is: **each declared argument is split once into literal and token
segments, and rendered from that immutable template. A value inserted for one
token is opaque — never re-scanned, never recursively expanded, never able to
become another token.** One declared argument always yields exactly one argv
element.

Adversarial values that must render literally: a model containing `{model}`,
`{task}`, `{standing_file}`, `{workspace}`, `{resume}`, a newline, a space, a
backslash, `$1`, and a leading `-`.

Three details round 2 asked for, answered:

- **A token appearing twice in one argument is substituted twice.** Every
  occurrence, not the first. A row spelt `["--model={model}", "--tag={model}"]`
  is doing something ordinary.
- **An unknown token stays literal.** `{mdoel}` is not syntax; it is text, and it
  reaches the worker as text. Cowork does not guess at a misspelling, because
  guessing is how a row silently stops meaning what it says.
- **A model containing a NUL is already refused, and not by this slice.**
  `Dispatcher.swift:364` refuses a NUL in the dispatch name before any branch
  decides what kind of backend it is — "a NUL ends a C string, so an argument
  carrying one reaches the child truncated". The model comes out of that name, so
  it inherits the refusal. Nothing to add; a test pins it.

**No escape grammar, and no longer for the reason v3 gave.** v3 declined one on
consistency grounds and propped that decline on a claim round 3 disproved. The
escape is not needed at all now: `{model}` is meaningful only inside `model_args`,
a key no existing config has, so a literal `{model}` anywhere else is text and
always was.

## The model is hostile text on every surface that shows it

The model comes from a caller, and this slice now requires `list` and `status` to
display it. Those surfaces already carry three known forgery defects of exactly
this kind — a task containing a newline can forge a status field, and a worker can
forge status lines above the output fence — so a model rendered raw would be a
fourth of the same family, added by the slice that was told about the first three.

The model is rendered through the **same escaping every other caller-supplied
field already uses**, never interpolated raw, on every surface: `list`, `status`,
`capabilities`, and any refusal that quotes it back. A model containing a newline
or a terminal control sequence must not be able to add, move or forge a line.

## The record must keep the ROUTE, not just the string

v2 said the stored backend string was enough, because a record already keeps the
whole `zen/big-pickle`. Round 2 showed why that is wrong, and the argument is the
same one that killed precedence in round 1:

```
  [cli."zen/big-pickle"]   exact row, wins outright, NO model
  [cli.zen]                model-aware
        │
        └── dispatch zen/big-pickle  →  the EXACT row runs
                │
                └── user later deletes the exact row
                        │
                        └── follow_up on that record now re-splits the string,
                            finds [cli.zen], and continues a conversation
                            against a DIFFERENT backend and a model nobody chose
```

Re-splitting a stored name is reconstruction, and reconstruction can disagree
with what actually ran. So the record keeps **which route was taken and which
model was used**, decided once at dispatch and never derived again.

### An absent route is history at an old version and damage at the current one

v3 said "absent means exact-name CLI, no model". **That was wrong, and round 3
caught it:** `provider/model` dispatch shipped long before this slice, so records
holding `nvidia/meta/llama-3.1-8b-instruct` with no route field already exist on
disk. Calling those exact-name CLI would break every one of them.

Absence proves one thing — that the record was written before routes were
recorded — and it licenses re-derivation under the **pre-slice grammar**, which
had two outcomes and could never produce a model-CLI route:

```
  exact CLI row name  →  exactCLI      the old rule, unchanged
  provider/model      →  provider      the old rule, unchanged
  ── and never modelCLI, because no build that wrote such a record had it
```

**But the version proves which GRAMMAR existed, not which CONFIGURATION did** —
round 4's finding, and it is right. Re-running an old rule against a file the
user has since edited can still land somewhere new:

```
  a record written by [cli."zen/big-pickle"]
        │
        ├── user deletes that row and adds [provider.zen]
        └── the pre-slice rule now resolves the SAME record as an ENDPOINT
```

Round 5 pushed once more: even "exactly one candidate exists today" is not proof,
because that one candidate may be a provider row added after an exact CLI row was
deleted. It named the only thing that could answer it — **an immutable record
field that already proves which transport ran** — and said v5 did not identify
one.

**There is one, and it was there the whole time.** Read from the source, not
inferred:

```
  Dispatcher.swift:407   an endpoint dispatch — "this build stores no
                         continuation" — never carries continuation evidence
  Dispatcher.swift:474   the CLI launch path is the ONLY writer of it
                         · 557 · 921
  Dispatcher.swift:844   follow_up cannot proceed without one at all
```

So a legacy record that reaches resolution inside `follow_up` **has** a
continuation, and only a CLI dispatch can have produced one. The transport is
established by the bytes, not by today's file:

| A legacy slash-bearing record reaching `follow_up` | Resolve |
|---|---|
| a `[cli.*]` row of that exact name exists today | to that row |
| it does not | refused, as an unavailable backend already is |
| a `[provider.*]` matches the prefix | **irrelevant — never eligible** |

Never modelCLI at any branch. This is stricter than v5 in the case that matters
and looser than round 5 proposed: a follow-up that legitimately works today keeps
working, and the transport can never swap.

It also narrows a hazard that **already exists in the shipped build** — a deleted
exact row replaced by a same-named provider makes `follow_up` refuse with
`endpointHasNoContinuation`, a reason about models that has nothing to do with
why the record cannot be continued.

This repo has already been bitten by the more generous version of this, and the
comment on `versionThatDemandsACause` is the monument: a rule was applied to bytes
that predated it, and "the stored version had not moved, so nothing could tell an
old record from a broken new one." So the second half of the rule is that scar's,
reused verbatim:

> **`version` gates the DEMAND and never the contradiction.**

```
  version < versionThatCarriesAModelRoute   absent route is HISTORY
                                            → re-derive under the PRE-SLICE rule
  version ≥ versionThatCarriesAModelRoute   absent route is DAMAGE
                                            → refused, never guessed
```

That closes the mixed-root question rather than hoping it away. A partial write,
an older binary re-installing a record it did not understand, two binaries
sharing a records root — every one of them produces a record whose version says
it should carry a route and does not, and every one of them is refused instead of
being quietly downgraded into "no model". The version is bumped in the same commit
that adds the field, because a field added without moving the version is the
precise mistake the comment above is a monument to.

`list` and `status` surface the model, because a caller looking at five live
dispatches against one row needs to see which model each is.

## `follow_up` resolves separately, and breaks

Read from the source. `follow_up` does its own resolution, and it is a different
one from `dispatch`'s:

```
  Dispatcher.swift:810   endpoint?  backends[record.backend] == nil
                                    && providers[model.provider] != nil
                                          ↓ a model-CLI is neither
  Dispatcher.swift:836   guard let backend = configuration.backends[record.backend]
                                          ↓ "zen/big-pickle" is not a row name
                         REFUSED: backendNotVisibleNow
```

A model-CLI dispatch would therefore succeed and then be un-followable — the
worker ran, the handle was kept, and the follow-up is refused as though the row
had been masked. **The fix is one shared resolver used by both, not a second copy
of the rule in `follow_up`.** A rule written twice is a rule that will disagree
with itself; this file already carries a comment at line 808 saying `follow_up`
uses "the same branch `dispatch` uses", and the two are about to stop being the
same branch.

Acceptance: a model-CLI dispatch can be followed up, and the follow-up launches
**the same model** — re-derived from the record, never from today's default.

## Profile visibility — no wildcard, and v3's version was one

A project profile filters what may be named, and its vocabulary already has the
two shapes a dispatch can take:

```
  BackendIdentity   .cli(name)                    a whole row
                    .model(provider:, model:)     one model, named exactly
```

v3 said `.cli("zen")` should permit every model that row can reach. **Round 3 was
right to refuse that**, and with this file's own argument: the enum exists in the
shape it does because "there is no wildcard and no pattern, because a member that
matches by shape would let a backend added later join a profile nobody
revisited." A `.cli("zen")` that grants every future model the harness gains is
that wildcard wearing a different name. Writing the asymmetry down does not stop
it being a contradiction.

v4 then reused `.model(provider:, model:)` for both transports. **Round 4 killed
that too**, and the failure is the same family as every other one this review has
found — a permission surviving a change nobody revisited:

```
  a profile permits  .model(provider: "zen", model: "x")   for [provider.zen]
        │
        ├── user removes [provider.zen], adds a model-aware [cli.zen]
        └── the UNCHANGED profile now permits a CLI worker to run on this machine
```

Authorization that cannot tell an HTTP request from a spawned process is not
authorization. So the selector carries the transport, and there is a new case
after all:

```
  .cli("zen")                            permits a BARE dispatch to zen
                                         (which a model-aware row refuses anyway)
  .model(provider: "zen", model: "x")    permits the ENDPOINT zen/x
  .cliModel(row: "zen", model: "x")      permits the CLI zen/x          NEW
```

A profile that wants a model-aware row must name its models, exactly as it must
for endpoints. It costs nothing in the common case: a project that selects no
profiles may name everything, and that is most of them.

**And the refusal has to say which wall it hit.** A configured row that the active
profile does not permit must not read as `no such backend` — that sends someone
hunting in the wrong file. This build already has the right refusal for it,
`maskedBackend`, which names the backend and lists what the profile does allow;
a model-CLI route uses that one.

## Caller authority — stated, not discovered

Moving the model out of the row and into the dispatch genuinely widens what a
caller may reach: previously the config author chose the model, now the caller
does. **That is the requested feature, and it is already how every endpoint row
behaves** — `[provider.nvidia]` has always let a caller name any model NVIDIA
serves. This slice makes CLI rows consistent with that, deliberately.

What cowork does NOT do, and the row author should know: it places no constraint
on the model text. A row spelt `["-m", "opencode/{model}"]` confines the value
behind a fixed prefix; one spelt `["-m", "{model}"]` does not. **That confinement
is the row author's choice and never cowork's guarantee.**

**DECLINED, with the reason recorded:** round 1 proposed a declarative allow-list
or pattern on caller-supplied model text. Turned down for this slice — it is a
new config surface for a widening the endpoint path already shipped without one,
and adding it here would make CLI rows stricter than the provider rows they are
being made to match. If a future slice wants model authority constrained, it
should constrain BOTH transports at once.

## What "done" looks like

- One `[cli.zen]` row serves all seven free zen models, proven by dispatching at
  least two of them through the real binary.
- The three `[cli.omlx-*]` rows collapse to one, proven the same way.
- Both refusals above have a use-case row and a test that fails if the refusal
  is removed.
- The collision is refused at load, and a test proves adding a `[provider.zen]`
  row beside a model-aware `[cli.zen]` cannot silently retarget `zen/big-pickle`.
- An exact row named `[cli."a/b"]` resolves whole and is refused if it declares
  `{model}` — never by inferring a model from the slash in its own name.
- A model whose literal bytes are `{task}` reaches the worker as `{task}`.
- A row with a literal `{model}` in `args` and no `model_args` is NOT model-aware:
  `generator/anything` against it is refused, and the token reaches the worker as
  the text the row author wrote.
- `model_args` declared without `{model}` anywhere in it is refused at LOAD.
- A profile naming only `.cli("zen")` does NOT permit `zen/big-pickle`, and the
  refusal says the profile masked it — never `no such backend`.
- A profile permitting the ENDPOINT `zen/x` does not permit a CLI `zen/x` after
  the provider row is replaced by a model-aware CLI row.
- A legacy record followed up after its exact row was deleted and a same-named
  provider added does NOT become an endpoint dispatch.
  (Round 5 named this the single behaviour most likely to be wrong while a
  plausible suite still passes. It is the first failing test written.)
- A row declaring both `model_args` and a `[cli.*.session]` block is refused at
  load.
- The exact final argv of every collapsed row — zen, omlx, codex — is proven by
  driving the real binary, not by reading the array.
- A model containing a newline cannot add or forge a line in `list` or `status`.
- A model-CLI dispatch survives a restart: the route and the model are read back
  from the record, not re-split from its name.
- Deleting a `[cli."zen/big-pickle"]` row cannot change what a follow-up on an
  existing record continues.
- A record at the current version with no route is REFUSED; one at an older
  version with no route reads as an exact-name CLI dispatch and still works.
- `capabilities` says of every CLI row whether it takes a dispatch-time model, so
  a caller can tell `zen` from `zen/<model>` without reading the user's TOML.
- The `unimplemented()` failures have not moved. **There are 12, not the 14 this
  line claimed** — 9 in `DispatcherTests`, 2 in `GuardianRunTests`, 1 in
  `VerdictTests`, counted in the source rather than inferred from a run. The
  number was carried forward from an older slice, and a checklist item stating a
  figure nobody can reproduce is an item that cannot be satisfied. The coverage
  audit found it by trying.
