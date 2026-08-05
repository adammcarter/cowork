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

## v3 — after round 2, and the slice found a live defect in shipped code

Round 2's first change went further than mine: **resolve each accepted
executable once at config load, store the absolute path in the immutable
snapshot, and have dispatch execute that stored path.** Validating a name and
searching again later is not enough — directory contents change between the
two searches, so `capabilities` could inspect one executable while `dispatch`
launches another.

Chasing that, I found something worse, and reproduced it.

### ⚠ A bare executable name is resolved against the CALLER'S WORKSPACE

```
  ProcessControl.swift:182   posix_spawn(...)      ← NOT posix_spawnp
                             no PATH search, ever
  the child's cwd            the WORKSPACE, via the fchdir file action
  Configuration.swift:263    accepts ANY string as `executable`,
                             expands `~`, requires nothing else
```

`posix_spawn` performs no PATH search, so a non-absolute executable is a path
relative to the child's working directory — which this build deliberately sets
to the caller's workspace. Reproduced in a scratch directory: an executable
file named `claude` planted in the "workspace", `posix_spawn(b"claude")` with
cowork's own reviewed PATH, cwd set to that directory:

```
  posix_spawn(b'claude') -> SUCCEEDED, status 0
  IMPOSTOR-RAN
```

**A repository containing a file named `claude` decides which program runs.**
The reviewed PATH — the whole mechanism that exists so a worker's command name
cannot be redirected — is not consulted at all, because nothing searches it.

This is live rather than latent: the reader accepts `executable = "claude"`
today. It predates this slice; `capabilities` uncovered it by forcing the
question "what does runnable MEAN for a bare name?", which is the argument for
asking that question of every tool.

**The fix belongs in this slice** because a capability row cannot be truthful
while the thing it describes is decided by a directory: **the reader resolves
`executable` to an absolute path at load, or rejects the row by name.** No
relative executable survives into a snapshot, so nothing downstream can be
redirected, and `capabilities` describes exactly the file `dispatch` will
launch.

### Round 2's other answers, accepted

- **The check moves into the reader**, and its failure is snapshot-relative
  rather than a timeless verdict: installing the executable afterwards needs a
  configuration reload, and the row says that rather than implying the world
  is fixed.
- **No observation timestamp is required for correctness.** A response-level
  `observed-at` is useful provenance; the snapshot revision and the evidence
  basis carry more weight and are what a row states.
- **A narrowed name that is not configured is REFUSED** as `unknownBackend`.
  The vocabulary is the union of accepted and configuration-rejected backends
  in the current snapshot — closed, so an empty answer would conceal a typo.
- **`context_dependent` is DELETED.** This build cannot reach it, and shipping
  an unreachable case is shipping an untested public promise.
- **No aggregate status.** No `available`, no `usable`, no `recommended` — the
  state matrix is explicit, including `not_applicable` and
  `not_performed_due_to_configuration_rejection`, so a caller cannot read a
  verdict where there is only evidence.

### A second, smaller finding: a comment that advertises a forbidden capability

`Invocation.overriding(_:)` merges a backend's declared environment over a base
with **the backend's entries winning**, and its comment says so approvingly:

```
  /// This invocation laid over a base environment. The backend's own entries
  /// win, which is how a row puts its own bin directory at the head of PATH.
```

**A row cannot do that, and must not be able to.** `PATH` is in
`ChildEnvironment.protectedExactly` — refused at config load and filtered again
at environment-build time, precisely so a row cannot choose which program runs.
The method is also DEAD: production builds the child environment only through
`ChildEnvironment.built(declaring:)` (`Guardian.swift:357`), which applies the
filter; `overriding` is called nowhere.

So this is not a live hole — it is a comment describing a forbidden behaviour
as a feature, attached to unreachable code. That is how somebody later
"restores" it. The method goes, or its comment does.

`standingFile` and `workspaceArguments` carry workspace-token substitution but
are not paths cowork itself opens, so neither is a second route to the
executable defect. Confirmed by search rather than assumed: neither name
appears in `Guardian` or `ProcessControl`.

## v4 — after round 3: the guarantee needs TWO layers, not one

**The reader is not enough, and I had it as the whole fix.** Round 3's single
first change is a cross-layer invariant:

```
  LAYER 1  the configuration reader     resolves a bare name against the
                                        reviewed child PATH, freezes the
                                        absolute result, or REFUSES the row

  LAYER 2  the spawn seam               independently refuses ANY non-absolute
                                        process-image path, BEFORE the
                                        workspace fchdir is applied
```

A reader-only fix leaves pre-fix snapshots, internal constructors, restored
state and any future path that bypasses configuration entirely unprotected.
Layer 2 is where the guarantee actually has to hold, because it is the last
place before the kernel resolves the name — and POSIX is explicit that a
non-absolute `posix_spawn` pathname is interpreted relative to the child
working directory AFTER file actions, which is exactly what the reproduction
showed.

**A relative path containing a slash is REFUSED, not resolved.** `./claude`,
`tools/claude`, `../bin/claude` cannot be searched on a PATH, and there is no
stable base to resolve them against that the owner has defined. Only a bare
name — no slash — is resolvable, and only against the reviewed PATH, so a
command that works in the operator's shell but lives outside those four
directories is rejected rather than silently bound to a path the worker cannot
reach.

**Argv stays opaque, deliberately.** The audit covers every pathname cowork,
the kernel, a spawn file action or an isolation wrapper interprets after the
cwd changes — but ordinary arguments are the backend's business and MAY be
intentionally workspace-relative. Absolutising them would break correct
configurations to fix a problem they do not have.

**I overclaimed in v3 and it is corrected here.** I wrote that a capability
row "describes exactly the file dispatch will launch". It does not. An
absolute path is truthful as evidence ABOUT THE PATHNAME; replacement and
symlink races remain, so the row's claim stops at the name and never reaches
the bytes. That is the same discipline as every other row in this codebase:
state the evidence, never the conclusion.

**And there was never a truthful row for a relative value.** Without a
workspace argument, `capabilities` cannot know which file a relative executable
denotes — so the honest row was impossible, which is further evidence the
reader must reject them rather than describe them.

## Blast radius — operational, and it does not end with the patch

```
  a resident server holding a PRE-FIX snapshot stays vulnerable
      updating the binary or the config on disk does not repair
      an already-loaded snapshot: it needs a restart, or a reload
      through the fixed reader

  work already dispatched through a relative descriptor
      should be treated as potentially having executed
      workspace-controlled code
```

Both belong in the handoff, not only in the commit message.

## v5 — BUILDABLE (round 4), with the post-fchdir audit done

**The spawn-seam guard is a NAMED TYPED FAILURE, never a precondition crash.**
Reaching it means an invariant the reader was supposed to keep has already
been broken — but killing the server denies service to every other dispatch on
the strength of one bad row. So it surfaces as a launch failure carrying its
invariant provenance, and the resident server stays alive.

**Layer 2 is proven independently, and the test the reviewer specifies is the
right one.** A direct `Invocation` unit test proves only that a guard exists.
The decisive test bypasses the reader entirely, plants an executable in the
workspace, drives the REAL spawn seam, and proves four things together:

```
  ✔ the named refusal comes back
  ✔ posix_spawn is never called
  ✔ the planted executable leaves no sentinel and no output
  ✔ the server is still usable afterwards
```

The third is what distinguishes "we refused" from "we ran it and then said no".

### The post-fchdir audit, done rather than promised

Every path interpreted after the working directory changes:

```
  file actions      ONLY addfchdir, and it takes a DESCRIPTOR, not a path
                    (ProcessControl.swift:84) — there is no addopen anywhere
  spawn attributes  signal mask, signal dispositions, flags, process group
                    — no path among them
  loader variables  DYLD_ and LD_ are in protectedPrefixes, filtered at
                    environment-build time
  argv              opaque BY DESIGN, and may legitimately be
                    workspace-relative
```

**So the process image path is the only workspace-interpretable path today**,
and the guard covers exactly it.

**And the reason the audit is clean is itself a finding.** `standingFile`
appears only in `Configuration`, `Descriptor` and `Invocation` — never in
`Guardian` or `ProcessControl`; `isolation` is declared and not wired.
Standing instructions and worktree provisioning are among the deliberate
placeholders. They are paths cowork WILL interpret, and they do not exist yet
— so this invariant is a precondition of building them, not something to
retrofit afterwards. That belongs in the handoff.

The round-4 report carries the **76-item red matrix**: the two-layer tests,
the impossible-state refusals, the state matrix, and the operational cases.
