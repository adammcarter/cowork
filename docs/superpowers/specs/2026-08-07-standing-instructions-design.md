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

## Retained as evidence

What was delivered is recorded with the dispatch (ADR 025 clause 10), so a later
reader can tell what constraints the worker actually received, under the same
redaction as any other retained bytes.

## Explicitly out, and named so nobody assumes otherwise

```
  the repo-protection warning   ADR 025 clauses 6-7: where the standing file
                                lands inside a repo under version control,
                                cowork ensures it is ignored, or records a
                                durable unprotected-standing-file observation.
                                Real, and its own slice — it needs a git-state
                                question this build has never asked.
  follow_up and role tools      clause 8 names them as carriers too. Neither
                                exists in this build yet.
  reading the prose             cowork never interprets what it carries.
```
