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

## v2 — after round 1 (no-build), with one correction back

**`runnable` overstates and is gone. Two evidence layers replace it:**

```
  configuration:     accepted | rejected(reason)
  launch-preflight:  candidate_by_metadata
                   | unavailable(reason)
                   | context_dependent
```

A stat cannot establish a launch. macOS can still refuse an executable file
for a no-exec mount, an invalid or malformed image, a missing interpreter, or
Gatekeeper quarantine — none of which a look sees. `candidate_by_metadata` is
the honest ceiling of what looking buys, and separating the config's verdict
from the filesystem's keeps a backend the config REJECTED from being described
by a filesystem word at all.

**Correction to finding 2, verified in the source.** The reviewer's
context-dependent case — a relative or empty PATH component making resolution
workspace-dependent while `capabilities(backend?)` has no workspace argument —
**cannot arise in this build.** `ChildEnvironment.reviewedPath` is a fixed
constant, `/usr/bin:/bin:/usr/sbin:/sbin`, and PATH is in `protectedExactly`:
refused at config load AND unable to be displaced at build time, because a row
that could replace PATH could choose which program runs. There is no relative
component, no empty component, and nothing workspace-dependent to resolve
against. `context_dependent` stays in the vocabulary as a case the type admits
and this build never emits — better a named unreachable case than a rule that
has to be remembered.

**And the correction has teeth.** The spike resolved bare `claude` to
`/opt/homebrew/bin/claude` — on the HOST. The child's PATH does not contain
`/opt/homebrew/bin`. So a descriptor naming a bare `claude` resolves for the
person who wrote the config and NOT for the worker, and `capabilities` will
say so. That is precisely the failure this tool exists to surface, and
resolving against the server's environment would have hidden it.

**Accepted from round 1 without argument:**

- **The snapshot must be one snapshot.** `Configuration.unrunnableBackends`
  already carries the reader's refusals with reasons; `capabilities` reports
  those verbatim as `configuration: rejected(reason)` and never recomputes a
  verdict that could contradict the config the running server actually holds.
- **Rows are bounded and rendered safely.** An executable path, a rejection
  reason and an endpoint URL are all strings from a file somebody edited. They
  go through the shipped `RenderedField` — escaped, bounded, bidi-isolated —
  exactly as a task preview does. The escaping slice's reasoning carries: the
  question is not who wrote the string, it is who READS it.
- **`reachability: not_checked` for endpoints**, stated rather than implied.
- **Interactive support stays `configured_unverified`** (ADR 007 clause 8).

**Credential disclosure — narrower than the reviewer feared, and closed
anyway.** A `Provider` holds `baseURL` and a `CredentialReference` — a
reference, not a secret, and the config reader already refuses a credential
that is the literal secret (there is a shipped journey for it). So a row
cannot leak a key through the credential field. But `baseURL` is a free string
and a caller could write `https://user:token@host/`, so the row reports the
endpoint's **scheme, host and port only** — never userinfo, never a path or
query.

## Open for round 2

1. **TOCTOU wording.** Does a row carry the instant it looked, or is
   "candidate_by_metadata" self-evidently a look rather than a promise?
2. **The narrowing argument** for an unconfigured name: refusal or empty?
3. Whether `context_dependent` should exist at all given this build cannot
   reach it — a case that never fires is a case nothing tests.
