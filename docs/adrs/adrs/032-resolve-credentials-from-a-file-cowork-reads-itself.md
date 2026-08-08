# ADR 032: Resolve credentials from a file cowork reads itself

## Status

Accepted — 2026-08-08

## Purpose

Make a credential reference resolvable from cowork's own installation rather than from whatever environment the process happened to inherit, so a key's availability is a property of the machine's configuration and not of who started the server.

## Context

[ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) fixed how a credential is *named* — configuration stores a reference such as `env:NVIDIA_API_KEY`, never a value. It did not say where the value comes from, and the only implementation reads `ProcessInfo.processInfo.environment`. That makes a credential's presence depend entirely on the environment of the process that spawned cowork.

Observed on a developer machine on 2026-08-08. The key sat in a mode-600 file beside the configuration; cowork could not see it. A line in `~/.zshenv` had to export it first, because the shell that starts an MCP server is non-interactive and reads only that file. The same cowork started from `launchd` — which [ADR 029](029-run-one-resident-cowork-station-per-user.md) makes the normal way to run it — would have had no key at all.

The failure mode is what makes this worth a decision rather than a note. A missing credential does not announce itself as "nobody loaded the file". It surfaces as an absent value, and downstream as a provider rejecting a request: a different problem, in a different component, with a different fix. An operator debugging an authentication error will not think to inspect their login shell.

Cowork already owns a directory containing the user's configuration. A file beside it is the obvious place for the values that configuration points at, and requires no new concept, no daemon, and no platform API.

## Decision

1. **Cowork resolves an `env:` reference from its own credential file as well as from its process environment.** The file sits beside the resolved configuration file and is named `.env`. For the default installation that is `~/.cowork/.env`. It is located from the configuration path rather than from a fixed home-relative path, so a cowork told to read a different configuration reads that configuration's credentials and never the user's.

2. **The process environment wins, and cowork says nothing about it.** A name present in both resolves to the exported value. An export is the more specific instruction. The exposure this accepts is stated rather than overlooked: a stale but still-valid exported credential shadows the file's correct one, authorises against the wrong account, and — being valid — produces no rejection anywhere to reveal it. Refusing on disagreement was considered and declined in favour of keeping a per-run override.

3. **The file supplies credential values and nothing else.** The worker-environment construction policy of [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 5 is unchanged: a CLI child environment is constructed from an allow-list plus entries the backend's own row declares, and a value reaches a worker only under a name that row already named. What changes is that the value for such a name may now resolve from the adjacent file. A key configured for one backend cannot reach another because both were written in one file.

4. **Trust in the file is an exact predicate, established on the descriptor that is read.** The file is trusted only when the effective UID owns it, it is a regular file, no group or other permission bit is set at all, no extended ACL grants another party access, it is not a symbolic link, and it is within a declared size ceiling. Cowork opens it once without following links and without blocking, verifies that predicate on that open descriptor, and reads that same descriptor. A predicate checked against a pathname and then applied to a separately opened object is one object's permissions governing another object's bytes.

5. **Permissions are established at every resolution; the start-up check is preflight only and grants nothing.** Preflight exists so an operator learns at start-up rather than hours into a run, and it is skipped entirely unless the loaded configuration contains at least one credential reference that could resolve from the file — this file is expressly not configuration and does not take every backend down when nothing depends on it. Because authority lives at resolution, a file that did not exist at start-up and appears later is governed exactly like any other.

6. **A source fault is never reported as an absent credential.** The credential lookup carries typed failure: absent, unreadable, untrusted, and malformed are four distinct answers. A dispatch whose credential cannot be resolved fails before child launch or request disclosure, naming which. Reporting an unreadable file as a missing credential would have cowork state what it has not established, which is the rule this project holds above the others.

7. **Values are read at the last responsible moment, and no stronger memory claim is made.** [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 3 governs: the file is read when a dispatch needs a value, never held for the process lifetime. Cowork does not claim that resolving one name never materialises another; parsing a file holds what it parses.

8. **The file's grammar is fixed here, and ambiguity is refused rather than resolved.** A line is a whole-line comment, a blank, or `NAME=value` with an optional `export ` prefix; the split is on the first `=`; matching surrounding quotes are stripped; surrounding whitespace, a trailing carriage return and a leading byte-order mark are stripped; a `#` after the `=` is value; an empty value is absence. A duplicate name, a name that is not a valid environment-variable name, a line that is none of the three forms, a NUL byte, invalid UTF-8, and a file over the ceiling each refuse. Interpolation, multi-line values, and comments after a value are not supported and are refused rather than partially honoured.

9. **A diagnostic from this file never quotes it.** A parse failure carries the path, the line number, and the structural fault — never the line, never a candidate value, and a name only once that name has validated. [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 7 redacts *known* credential bytes, and bytes on a malformed line are not yet known to be a credential; this clause covers the window that leaves open. The file itself is read and never written, and is never copied into a record, transcript or capability row.

10. **This changes nothing about identity.** [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 10 stands: a continuation fingerprint, configuration digest or capability row carries the credential *reference*, and where a build commits to a resolved value it commits to a keyed digest of it. Which source answered does not enter any of them, because a key that moved from a shell export into the file is the same key.

11. **One dispatch resolves at most one credential today, and a second one makes resolution a transaction.** Only an endpoint provider carries a reference, and at most one. Should a CLI row gain a credential, or a provider gain a second, resolving several names for one launch must read one generation of the file and satisfy every name from it, or a child can receive a credential set that never existed in any generation.

## Consequences

A credential now works the same way whether cowork is started by a terminal, an IDE, or `launchd`, which is the condition [ADR 029](029-run-one-resident-cowork-station-per-user.md) makes normal. The shell wiring that compensated for this can be deleted.

A user whose credential file is group- or world-accessible will find cowork refusing where it previously ran — but only when a configured backend could actually have used it. That is the intended trade, and the narrowed scope is what keeps it from being a foot-gun for someone with a stale file and no `env:` reference anywhere.

Verifying trust on the descriptor at every resolution costs a `fstat` on the credential path. It is the price of the guarantee being about the bytes that are read rather than about a pathname observed earlier, and clause 5 of an earlier draft claimed the weaker thing before an adversarial round removed it.

The credential lookup's signature changes, so every implementation and every caller changes with it. The alternative was an optional that collapses four different answers into one, which is the shape of defect this project exists to refuse.
