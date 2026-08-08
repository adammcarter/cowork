# ADR 032: Resolve credentials from a file cowork reads itself

## Status

Accepted — 2026-08-08

## Purpose

Give a credential reference a launcher-independent source, so a key that is present on the machine can be found regardless of how cowork was started, and so a failure to reach it is never reported as the key being absent.

## Context

[ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) fixed how a credential is *named* — configuration stores a reference such as `env:NVIDIA_API_KEY`, never a value. It did not say where the value comes from, and the only implementation reads `ProcessInfo.processInfo.environment`. That makes a credential's presence depend entirely on the environment of the process that spawned cowork.

Observed on a developer machine on 2026-08-08. The key sat in a mode-600 file beside the configuration; cowork could not see it. A line in `~/.zshenv` had to export it first, because the shell that starts an MCP server is non-interactive and reads only that file. The same cowork started from `launchd` — which [ADR 029](029-run-one-resident-cowork-station-per-user.md) makes the normal way to run it — would have had no key at all.

What makes this a decision rather than a note is the diagnosis it produces. `Provider.resolvedCredential` throws `Unusable.credentialMissing` the instant a lookup returns nil, so a key that exists on disk and is merely unreachable is reported by cowork, in cowork's own words, as *missing*. Adding a second source without changing that seam would extend the same false statement to a file that is unreadable, untrusted or malformed.

Cowork already owns a directory containing the user's configuration. A file beside it is the obvious place for the values that configuration points at, and requires no new concept, no daemon, and no platform API.

## Decision

1. **Cowork resolves an `env:` reference from a credential file beside its configuration, as well as from its process environment.** The file is named `.env` and is found in the configuration's own directory — `~/.cowork/.env` for the default installation — rather than at a fixed home-relative path, so a cowork told to read a different configuration reads that configuration's credentials.

2. **The process environment has the higher precedence, and cowork says nothing when it shadows the file.** The exposure this accepts is stated rather than overlooked: a stale but still-valid exported credential shadows the file's correct one, authorises against the wrong account, and — being valid — produces no rejection anywhere to reveal it. Refusing on disagreement was considered and declined in favour of keeping a per-run override. Cowork does not claim to know that an inherited variable was exported deliberately for this run; it cannot establish that.

3. **What this makes launcher-independent is the fallback, not the effective credential.** When the process environment supplies no non-empty value for a name, the file supplies one however cowork was started. Clause 2 keeps the effective credential launcher-dependent by policy, and no claim to the contrary is made anywhere.

4. **The file supplies credential values and nothing else.** The worker-environment construction policy of [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 5 is unchanged: a value reaches a child only under a name that child's own row already declares. What changes is that the value for such a name may now resolve from the adjacent file.

5. **Configuration and credential file are bound to one pinned directory descriptor.** At start-up cowork acquires the configuration's directory without following a final link and establishes on that descriptor that the effective UID owns it, that it is a directory, that no group or other permission bit is set, and that no extended ACL grants another party access. The configuration is read through that descriptor and `.env` is later opened with `openat` relative to the same one. Trusting only the final file is not sufficient: `O_NOFOLLOW` protects the last path component, so an intermediate directory replaced by a symlink can redirect a later lookup to a different, entirely valid, owner-only `.env`.

6. **Trust in the file is an exact predicate established on the descriptor that is read.** The file is trusted only when it is a regular file, owner read is present, owner execute is absent, no group or other permission bit is set, no extended ACL grants another party access, and it is within the ceiling. Owner write is permitted, so `0400` and `0600` are both trusted and `0700` is not. Cowork opens it once, without following a link and without blocking, verifies that predicate on the open descriptor, and reads that same descriptor. Replacing or unlinking the pathname afterwards cannot affect the read.

7. **The predicate establishes present state and makes no claim about history.** Measured on macOS on 2026-08-08: a writable descriptor opened before `chmod 0600` continues to write after it, while `fstat` on cowork's own descriptor reports `0600` throughout. Recovering a credential file that was writable by another party therefore means replacing the inode — writing a fresh file in the trusted directory and renaming it into place — and never `chmod` alone. Cowork cannot detect the difference and does not pretend to.

8. **Permissions are established at every resolution; the start-up check is preflight and grants nothing.** Preflight exists so an operator learns at start-up rather than hours into a run. It runs only when at least one loaded `env:NAME` reference returns absent from the launch-environment source under the same empty-value rule used at resolution — a name the environment already supplies can never reach the file, and refusing service over it would be a foot-gun. Because authority lives at resolution, a file that did not exist at start-up and appears later is governed exactly like any other.

9. **A source fault is never reported as an absent credential.** The lookup carries typed failure with one vocabulary throughout: `absent` when the entry does not exist under the pinned directory or the parsed file has no non-empty value for the name; `unavailable` when cowork could not open, query or read it, which is an observation about the resolver and not about the file; `untrusted` when the object is positively established to violate clause 6; `oversized`; and `malformed`. A dispatch whose credential cannot be resolved fails before child launch or request disclosure, naming which.

10. **Values are read at the last responsible moment, and no stronger memory claim is made.** [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 3 governs: the file is read when a dispatch needs a value and is never held for the process lifetime. Cowork does not claim that resolving one name avoids materialising another; parsing a file holds what it parses.

11. **The ceiling is enforced by the reader, and the name limit is owned by the reference type.** The file is bounded at 65,536 raw bytes inclusive, enforced by reading at most one byte beyond it and failing when that byte exists — an `fstat` size is an early refusal and not a bound, because an inode can grow after it is measured. A credential name is bounded at 256 ASCII characters inclusive by the shared `CredentialReference` validator, used by both the configuration reader and this parser, so configuration cannot accept a name the file could never legally define.

12. **The file's grammar is an ordered pipeline, and ambiguity is refused rather than resolved.** Byte cap, NUL refusal, UTF-8 validation, BOM stripped at offset zero only, split on LF with at most one terminal CR stripped, comment and blank classified using ASCII space and tab as the only layout bytes, optional `export ` prefix, split on the first `=`, layout trimmed around the name and the still-quoted value, name validated, one matching quote pair stripped without re-trimming the interior, and an empty result treated as absence. There is no inline-comment syntax: every byte after the first `=` is value. A duplicate name, an invalid name, and a line that is neither comment, blank nor assignment are malformed. Interpolation and multi-line values are not supported and are refused rather than partially honoured.

13. **A diagnostic from this file never quotes it.** A parse failure carries the path, the line number, and the structural fault — never the line, never a candidate value, and a name only once it has validated. [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 7 redacts *known* credential bytes, and bytes on a malformed line are not yet known to be a credential. The file is read and never written, and is never copied into a record, transcript or capability row.

14. **This changes nothing about identity.** [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) clause 10 stands: a continuation fingerprint, configuration digest or capability row carries the credential *reference*, and where a build commits to a resolved value it commits to a keyed digest of it. Which source answered does not enter any of them.

15. **One dispatch resolves at most one credential today, and a second one makes resolution a transaction.** Only an endpoint provider carries a reference, and at most one. Should a CLI row gain a credential, or a provider gain a second, resolving several names for one launch must read one generation of the file and satisfy every name from it, or a child can receive a credential set that never existed in any generation.

## Consequences

A key present on the machine is now findable however cowork was started, which is the condition [ADR 029](029-run-one-resident-cowork-station-per-user.md) makes normal, and the shell wiring that compensated for this can be deleted. Clause 2 means the *effective* credential still depends on the launcher when the environment supplies one; that is a deliberate trade and clause 3 keeps the documentation honest about it.

Pinning the configuration directory changes how configuration itself is read — through a held descriptor rather than by pathname. That sounds wider than it is: `CoworkTOML.read(_:)` already accepts text, so only the acquisition of the bytes changes and the parser is untouched, and the `open(O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` plus `openat` idiom this needs is already in `WorkerDeclaration` and `Standing`. It is a small change in one place, and it is what makes clause 5 true rather than nearly true.

The credential lookup's signature changes, so every implementation and every caller changes with it. The alternative was an optional that collapses five different answers into one, in a component that already turns nil into the words "credential missing".

A user whose credential file is group- or world-accessible will find cowork refusing where it previously ran — but only when a configured backend could actually have used it. A user who tightens such a file with `chmod` has not necessarily fixed it, and clause 7 says so rather than letting a green light imply otherwise.
