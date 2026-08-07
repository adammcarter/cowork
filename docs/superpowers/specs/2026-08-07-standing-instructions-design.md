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

So cowork chooses a path in its **own records root**, not the workspace, whenever
the backend can be told where to look:

```
  standing_args declared    →  the file lives under <records>/<id>/, outside any
                               repository, and the flag points the worker at it.
                               NOTHING is written into the user's tree.

  no standing_args, so the  →  the file must live where the agent's own seeded
  agent reads a fixed path     config expects it, which may be inside a repo.
                               Cowork establishes that the exact path is ignored
                               by that repository BEFORE launch, and REFUSES if
                               it cannot establish it.
```

ADR 025 clause 5 already says cowork chooses the path. The shipped example
anchors it at `{workspace}` because the agent it documents reads a relative path
from its own config — that is the constrained case, not the default one.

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

**Naming a file and neither way of pointing at it is the one combination that
fails silently**: cowork writes the prose faithfully and nothing ever opens it.
That is a configuration mistake and the shipped docs say so; this build refuses
it at load rather than at dispatch.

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
  standing=true                  the mechanism is present — `standing_file`,
                                 with or without `standing_args`
  cli.standing-needs-workspace   {workspace}-anchored, so an unconfined dispatch
                                 is refused before an id exists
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
  the file is {workspace}-anchored and   refused before an id exists, because a
    the dispatch is unconfined           path with nowhere to live is not a path
  prose that is empty                    an instruction that instructs nothing
  prose over 64 KiB                      refused rather than trimmed — clause 2
                                         forbids partial delivery, and a truncated
                                         rule is worse than an absent one
```

Delivery is verbatim or the dispatch is refused **by name**. Cowork does not
truncate, reformat, summarise, re-encode, or partially deliver standing prose.

## Retained as evidence — of what cowork DID, never of what the worker read

Round 1 caught this design contradicting itself: it admits in one section that
cowork can never watch an agent load the file, then in another claims the record
shows what the worker "actually received". Only one of those can be true, and it
is the first.

So the record carries stages cowork actually observed, and stops there:

```
  standing.requested            the caller supplied prose, and its bytes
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

## Explicitly out, and named so nobody assumes otherwise

```
  the unprotected-file WARNING  ADR 025 clauses 6-7 allow a dispatch to run
                                anyway and carry a durable warning where ignore
                                cannot be verified. This build does not: it
                                REFUSES instead. Refusing is the smaller
                                promise, and a warning is only worth having once
                                somebody reads warnings.
                                (The ignore CHECK itself is now IN — round 1
                                showed deferring it lets a worker commit the
                                user's standing prose.)
  follow_up and role tools      clause 8 names them as carriers too. Neither
                                exists in this build yet.
  reading the prose             cowork never interprets what it carries.
```
