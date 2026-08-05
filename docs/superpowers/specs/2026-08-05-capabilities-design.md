# `capabilities` — the frame

cowork-v2, branch `capabilities`. The sixth of ADR 016's ten tools, and the
first that answers a question asked BEFORE any work is dispatched.

## The frame (decided by the owner)

**It looks; it does not run.** Read the configuration snapshot and check the
executable is actually there and runnable — a filesystem check, no process
spawned, no side effect. The alternative (probe each backend with a harmless
run) was refused: it turns a read into a tool that executes things, costs
seconds per call, and buys proof of one moment that is stale by the next.

**Its purpose is choosing a backend before dispatching** — not diagnosing a
failure afterwards. Row detail is tuned to that one decision: can I send work
here, and will it hold a conversation.

```
capabilities()
──────
claude   runnable      /usr/local/bin/claude
         interactive: configured, unverified
codex    runnable      /opt/homebrew/bin/codex
         interactive: configured, unverified
grok     NOT RUNNABLE  /usr/local/bin/grok — no such file
omlx/…   endpoint      https://127.0.0.1:8062 (not contacted)
```

## What ADR 016 and ADR 007 already fix

```
  016 c2   capabilities(backend?) -> rows
           "Enumerate visible backends and capability provenance,
            optionally narrowed to one identifier."

  007 c8   "Descriptor-declared session and follow-up support are
            reported as `configured_unverified` unless the current
            capability probe itself performs a reviewed handshake."
```

Clause 8 is the load-bearing one and it agrees with the owner's frame: a
look-only build must NEVER promote a declared capability to a proven one.
Every interactive claim in a row is `configured, unverified` and says so.

## Spike — done, and it drew the line for me

Seven runnability checks in **6.3 ms**, and the distinctions are real:

```
  /bin/sh                  runnable        mode -rwxr-xr-x
  /usr/local/bin/claude    absent          no such file
  /etc/hosts               not executable  mode -rw-r--r--
  /usr/share/man           not a file      is a directory
  claude                   bare name       PATH -> /opt/homebrew/bin/claude
```

**A bare executable name is a case I would have missed.** A descriptor may name
`claude` rather than a path, and then runnability depends on PATH resolution —
which cowork constructs for the child rather than inheriting. A check that
resolved against the SERVER's PATH would answer a question about the wrong
environment.

**What a look establishes, and what it cannot:**

```
  ESTABLISHABLE BY LOOKING          NOT ESTABLISHABLE, EVER, BY LOOKING
  ────────────────────────          ───────────────────────────────────
  the file is absent   ← the one    it starts without crashing
    people actually hit             it speaks the declared protocol
  it is not executable              a credential it needs is present
  the path is a directory           interactive support is real
  a bare name does not resolve        (ADR 007 c8 forbids claiming it)
```

The left column is the whole value of the feature; the right column is why
every row must carry its provenance rather than a verdict.

**And some of it already exists.** `Configuration.unrunnableBackends` is a
`[String: String]` of backends the config reader already refused, with its
reason — so a row's worst case is partly computed. `capabilities` must not
recompute or contradict it.

## What I want attacked

1. **Bare names and PATH.** Cowork builds the child's environment rather than
   inheriting the server's. Which PATH does runnability resolve against — and
   if it is the constructed one, is a row's answer still true for a dispatch
   made a second later?
2. **Is `runnable` a claim I can support at all**, or does even a successful
   stat overstate? A file can be executable and be a broken symlink target, a
   wrong-architecture binary, or quarantined by Gatekeeper.
3. **TOCTOU.** The check and the dispatch are separate moments. Does the row
   need to say the check's time, or is "this is a look, not a promise" enough?
4. **Endpoint backends.** A provider row has no executable to stat. Is "not
   contacted" an honest row, or does listing an endpoint we have not spoken to
   imply an availability we have not established?
5. **The narrowing argument.** `capabilities(backend?)` — for a backend that is
   not configured at all, is that an empty result or a refusal? The `list`
   slice settled the analogous question and the answers may differ, because a
   backend name here is a CLOSED vocabulary (the config) rather than history.
6. **Disclosure.** A row carries an absolute executable path and possibly an
   endpoint URL. `list` had this argument about workspace paths and settled it
   with a trust invariant plus display escaping. Does that reasoning carry, or
   does a config-derived path differ from a caller-supplied one?
