# Standing instructions — prose the worker re-reads, or a refusal

**The frame was taken from the shipped product, not invented.** `~/.cowork/examples/config.toml`
documents this mechanism in full; ADR 025 decides it. This spec records what the
first bite builds and what it deliberately leaves.

## What it does

`dispatch` gains a `standing` argument: prose the caller wants the worker to see
on **every** turn, not just the first — durable task rules meant to survive the
worker's own context compaction.

Cowork carries it and never reads it. It does not know what an instruction is,
and could not tell a good one from a bad one.

## Where it already half-exists

```
  Descriptor.standingFile     parsed from `standing_file`, carried into
                              Invocation, and read by NOBODY
  standing_args               in `cliKeysNotYetBuilt` — accepted at load and
                              reported as unimplemented
  the dispatch argument       does not exist
  capabilities                reports standing=false for every backend, which
                              is honest today because no row declares the key
```

So this is not new vocabulary. It is finishing a wire that was left cut.

## The mechanism, from the shipped config

**CLI.** The row declares where the prose lives; the worker learns the path one
of two ways:

```
  standing_file = "{workspace}/.cowork-standing.md"     cowork writes it here
  standing_args = ["--append-system-prompt-file",       and tells the worker,
                   "{standing_file}"]                   OR the agent's own seeded
                                                        config names the path
```

Cowork writes the caller's prose verbatim, `0600`, and removes it when the
dispatch settles. The worker receives a **path**, never a copy of the prose in
its environment — ADR 006 keeps environments constructed and inspectable.

### The carrier lives OUTSIDE the repository by default

Round 1 killed the original shape, and it was right: a standing file sitting in
the workspace for the worker's whole life is a file an agent will commit. These
workers run `git add -A && git commit` as ordinary behaviour, and `0600` does
not stop the same user's git from staging it. Removing the file at settlement is
far too late — the commit already happened.

So in this bite, **the carrier requires `standing_args`, and lives only in
cowork's own records root**:

```
  standing_file + standing_args  →  the file lives under <records>/<id>/,
                                    outside any repository, and the declared
                                    flag points the worker at it. NOTHING is
                                    ever written into the user's tree.

  standing_file alone            →  NOT standing-capable in this build. The
                                    row is refused standing prose exactly as a
                                    row with no mechanism at all is
                                    (cli.standing-not-wired), and capabilities
                                    says standing=false.
```

The fixed-path carrier — an agent whose own seeded config names a path it
reads, with no flag for cowork to use — is **out of this bite**, killed by
round 2 twice over. First, its prose lives inside the repository and is
protected only by an ignore fact established before launch; a worker can edit
the ignore configuration mid-run and then commit the prose, so a point-in-time
check cannot provide the lifetime invariant. Second, `standing=true` for such a
row would claim a binding — that the agent's external config still points at
this carrier — which cowork has no dispatch-time way to observe. Dropping the
branch closes both at once, and costs only rows that can be given
`standing_args` instead.

ADR 025 clause 5 already says cowork chooses the path; the shipped example's
`{workspace}` anchor exists for the fixed-path case this bite excludes.

**"Outside the repository" is a resolved-filesystem fact, not a lexical one**
— the records root is resolved and compared by real location, because a
records root reachable through a symlink into a repo would put the prose back
where round 1 found it.

### The path is claimed, not merely written

Two dispatches into one workspace would otherwise write the same documented
filename, and the second would overwrite the first's rules and then delete them
while the first was still running. The path is therefore claimed exclusively
before launch:

```
  created exclusively, never following a symlink
  a path that already exists and is not this dispatch's is a REFUSAL, never
    something to overwrite or adopt
  cowork unlinks the file IDENTITY it created, never whatever now sits at
    the name — a worker may have replaced it
```

### A carrier that outlives its dispatch is never launched through

Cowork can be SIGKILLed between writing the file and settling, which leaves the
prose on disk. That matters more than ordinary litter: an agent whose seeded
config reads a fixed path would silently inherit a dead dispatch's rules as its
own. So the claim is durable, reconciled at startup, and a stale or unowned
carrier is cleaned or refused before any launch — never launched through.

**Cleanup is recorded as an observed outcome**, not assumed. A removal that
failed is a fact about this dispatch, in the same way a teardown failure is.

**A row naming `standing_file` alone still LOADS — the refusal is at dispatch.**
RED caught this spec saying both "refused at load" here and "refused at
dispatch" above, and only one can hold. The dispatch-time reading wins, on
shipped evidence: the example config's opencode row is exactly this shape, and
`ConfigurationTests` pins it as `parsedButNotPerformed` — refusing at load would
take the specification file and a shipped test with it. Such a row is simply not
standing-capable in this build (`standing=false`); prose sent to it refuses as
`cli.standing-not-wired`. The declared `standing_file` value is presence-
signalling for a future bite; the carrier's actual path is cowork's, under the
records root.

**An endpoint dispatch writes no carrier at all, and retention is not a
carrier.** RED found these two rules reading as a contradiction: the prose is
retained with every dispatch (ADR 025 clause 10), so "no file under
`<records>/<id>/` holds the prose" cannot be right. The distinction is a
standalone file whose bytes ARE the prose — that is a carrier, and a model
dispatch has none, because there is no worker to hand a path to. The prose
embedded inside the record is retention, and every dispatch has it.

**Endpoint.** No config knob. Cowork owns the message list, so the prose rides
on every request its dialect encodes.

## What the spike proved, on this machine

```
  ✔ claude --append-system-prompt-file <path>
      accepted AND delivered: with a file saying "answer everything with exactly
      BANANA", `claude -p "What is 2+2?"` replied BANANA. The prose reaches the
      SYSTEM prompt, which survives compaction by construction rather than by
      the agent's diligence — the stronger carrier, as the shipped config says.
  ✔ opencode needs no cowork flag: its seeded config's `instructions` key names
      the path.
  ✘ codex has no system-prompt mechanism at all — only `-c key=value` overrides.
      It is not standing-capable, and must REFUSE rather than accept rules no
      worker would ever read.
```

That last line is the load-bearing one: of the three CLI agents this user
dispatches to, one cannot carry standing prose, and the honest answer is a
refusal plus `standing=false`, never silent acceptance.

## What `capabilities` says, and why each part is separate

```
  standing=true                  the mechanism is present AND cowork itself
                                 operates it — `standing_file` and
                                 `standing_args` together. A row with the file
                                 key alone is standing=false in this build,
                                 because the pointer would live in external
                                 agent config cowork cannot observe
  cli.standing-unverified        cowork writes the file and can never watch the
                                 agent load it. Prose an agent never read looks
                                 exactly like prose that did not help
  endpoint.standing-in-request   a DIFFERENT claim, not simply a stronger one:
                                 it is about the request cowork SENT
  cli.standing-not-wired         the row declares no mechanism
```

Absence is a capability fact, not a runtime surprise (ADR 025 clause 4): a
caller can discover before dispatching that a backend will refuse.

## The refusals, each before the worker starts

```
  the backend declares no mechanism      cli.standing-not-wired
  prose that is empty                    an instruction that instructs nothing
  prose over 64 KiB                      refused rather than trimmed — clause 2
                                         forbids partial delivery, and a truncated
                                         rule is worse than an absent one
```

**The refusal and cleanup words are fixed here**, because a refusal a caller
cannot branch on is a refusal in English only:

```
  standing.empty            the prose instructs nothing
  standing.too-large        over 64 KiB, refused rather than trimmed
  standing.cleanup=removed | failed | already_absent
                            the observed cleanup outcome, recorded per dispatch
```

**`standing_args` must contain `{standing_file}`, checked at configuration
load.** Round 4 found the gap: a row declaring `standing_args =
["--some-unrelated-flag"]` would satisfy "both keys present", write the carrier,
launch, and record `standing.offered=argv` for a path that never entered argv —
precisely the false claim this slice exists to prevent.

**And `{standing_file}` in `standing_args` expands to the carrier path cowork
created under the records root** — never to the row's declared `standing_file`
value, which in this bite is presence-signalling. The existing
`Invocation.building` substitution of the declared value into
`Invocation.standingFile` is untouched mechanics of a field nothing acts on;
the two must not be conflated, and the carrier path is the only one a worker
is ever pointed at. A `standing_args` with
no `{standing_file}` substitution is a configuration refusal at load, like every
other malformed row. And `standing.offered=argv` is derived from the **actual
expanded argv** the worker was launched with, never from the presence of a
config key.

There is deliberately **no workspace-based refusal**. Round 3 caught the
leftover: with the carrier in the records root, a `{workspace}` anchor in
`standing_file` is not a location cowork honours in this bite — the carrier has
a home whether or not the dispatch has a workspace, so `standing` with
`workspace = null` simply works. A red test pins exactly that: `standing_args`
plus an unconfined dispatch creates the carrier under `<records>/<id>/` and
proceeds.

Delivery is verbatim or the dispatch is refused **by name**. Cowork does not
truncate, reformat, summarise, re-encode, or partially deliver standing prose.

## Retained as evidence — of what cowork DID, never of what the worker read

Round 1 caught this design contradicting itself: it admits in one section that
cowork can never watch an agent load the file, then in another claims the record
shows what the worker "actually received". Only one of those can be true, and it
is the first.

So the record carries stages cowork actually observed, and stops there:

```
  standing.requested=<bytes>    the caller supplied prose, and how much of it.
                                One fact carrying its own size, not a bare token
                                beside a separate standing.bytes= — RED asked
                                which, and this is the answer
  standing.written              cowork created the carrier at a path it owns
  standing.offered=<how>        the path was put in argv, or the agent's own
                                config is what reads it
  standing.load=unverified      ALWAYS, for the CLI carrier. cowork cannot see
                                a file being opened, and prose an agent never
                                read looks exactly like prose that did not help
```

"Delivered" and "received" are reserved for a proof cowork holds. It holds none
for a CLI worker. The endpoint carrier is different in kind — the prose is in a
request cowork sent — and says `endpoint.standing-in-request`, which is a claim
about the request and not about the model.

The prose itself is retained with the dispatch (ADR 025 clause 10) under the
same redaction as any other retained bytes, so a later reader can see what
constraints were put in front of the worker.

## Answers coverage review demanded, so nobody re-derives them

**`standing` + `interactive: true` is IN, and needs no special rule.** The
carrier lives until the dispatch settles; an interactive session settles at
`finish` or `cancel`, so the file simply lives for the session. This is the one
place in this build where "every turn" is literally reachable, and it falls out
of the settlement rule rather than out of new code. A row pins it.

**`standing_args` without `standing_file` is not a mechanism either.** The
presence rule is both keys; a row declaring only the flag loads as
`parsedButNotPerformed` exactly as a row declaring only the file does.

**`{standing_file}` substitution is SUBSTRING substitution.** A combined form
like `["--rules-file={standing_file}"]` is an ordinary spelling and must work;
an implementation checking for the placeholder as a whole argument would refuse
it at load and be wrong.

**The empty and oversize refusals are not CLI-scoped.** `standing.empty` and
`standing.too-large` apply to a model dispatch identically.

**The records root itself is the user's own trusted configuration.** "Outside
the repository" is resolved against it. A user who points the records root
inside a repository has configured that with their own hands, in the trusted
global origin — cowork does not police the user's choice of records root, and
this build does not claim to. What it guarantees is that the CARRIER never
lands in the caller's workspace.

**Two earlier sentences in this spec were false about the current build and
are corrected here rather than silently.** `capabilities` has no standing field
at all today — rows will GAIN one, not flip one — and "under the same redaction
as any other retained bytes" described machinery that does not exist; the prose
is retained as bytes, and redaction arrives when redaction exists.

## Explicitly out, and named so nobody assumes otherwise

```
  the fixed-path carrier        an agent whose seeded config names the path it
                                reads (the shipped example's opencode case).
                                Round 2 killed it twice for this bite: an
                                in-repo carrier is one a worker can un-ignore
                                mid-run and commit, and standing=true would
                                claim an external-config binding cowork cannot
                                observe. Rows that can take standing_args get
                                standing; the rest refuse honestly.
  the unprotected-file WARNING  ADR 025 clauses 6-7 — moot in this bite, since
                                no carrier lives in a repository at all.
  follow_up and role tools      clause 8 names them as carriers too. Neither
                                exists in this build yet.
  reading the prose             cowork never interprets what it carries.
```
