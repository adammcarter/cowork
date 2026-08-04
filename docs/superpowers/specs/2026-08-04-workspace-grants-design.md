# Workspace grants — design v3, after round 2

cowork-v2, branch `milestone-1-skeleton`. Rounds 1 and 2 both returned
**no-build**. v3 answers round 2 by separating two things that were sharing one
list, and by deleting two more fields.

## Principles

1. Core dispatch takes a working directory and 0..n additional workspace
   requests, each a directory plus an access policy.
2. The config TOML decides how an agent is told. Cowork is glue between that
   file and the worker process. No per-agent code.

Sugar/provisioning layers are out of scope. Core only.

## Round 2 findings, and the answers

| Finding | Answer in v3 |
|---|---|
| 1 · the first grant had two uncoordinated delivery channels | **`workingDirectory` is now its own singular field, delivered ONLY through the retained descriptor.** It never appears in argv. The `workspaces` list never affects the working directory |
| 2 · the descriptor did not make the swap unreachable | It does now, because the descriptor is the *only* channel for the working directory. Nothing else can redirect it |
| 4 · positional CWD selection silently redirects relative work | **Position carries no meaning.** The list is unordered |
| 3 · a present template does not establish the access is expressible | Nothing infers expressibility from a template existing. Cowork records only what it sent |
| 5 · `confinement: none` names a state cowork has not established | **The field is deleted.** Cowork says nothing about confinement at all |
| 6 · persisting verbatim argv is a durable secret surface | **Verbatim argv is not persisted.** The record carries the template's *key name* and the resolved paths, both of which are already non-secret |
| 7 · refusing every nested pair removes least-privilege | **Nesting is allowed when the inner grant is narrower.** Only duplicates and contradictions are refused |
| 8 · `delivered` has no truthful state when spawn fails | Three states, one of which is "the spawn never happened" |
| 9 · a grant cap does not bound generated argv | Both are bounded, and the argv bound is the binding one |

## The shape

```
dispatch {
  task:    "..."
  backend: "claude"

  workingDirectory: "~/repos/cowork-topic"    # REQUIRED, or explicit null.
                                              # ONE place. Delivered by holding
                                              # this directory's descriptor and
                                              # fchdir-ing the child into it.
                                              # NEVER passed as an argument.

  workspaces: [                               # 0..n. Unordered. These become
    { path: "~/repos/cowork", access: "read" },  # argv and NOTHING else.
  ]                                           # They cannot move the worker.
}
```

`workingDirectory: null` means unconfined — the worker starts in cowork's own
startup directory, which is today's documented behaviour. It must be typed out.

**The separation is the fix.** One mechanism per job: a descriptor decides where
the worker starts, argv carries every other request. Neither can override the
other because neither can reach the other's channel.

## What the record and `status` carry

```
working-directory: /Users/x/repos/cowork-topic
  delivery: descriptor            fchdir'd — this one cowork DID establish

workspace: /Users/x/repos/cowork
  requested: read
  delivery:  workspace_read_args  (the row's key, not the argv it produced)
```

Two fields, not three:

- **`requested`** — the caller's intent, recorded and never reinterpreted.
- **`delivery`** — how cowork tried to convey it, in one of three states:
  `descriptor` (the working directory only — cowork performed this itself and
  can attest it), `<template key>` (cowork substituted that row key and passed
  the result), or **`not-attempted`** (the spawn failed before any argument
  reached a process — finding 8).

There is **no confinement field.** Cowork does not confine a CLI worker and now
says nothing whatsoever on the subject, rather than saying `none` and thereby
implying a value is coming (finding 5).

The verbatim argv is **not** persisted (finding 6). The template's key name plus
the resolved path is enough to reconstruct what was sent from the config, and
neither is a secret. A row whose template contains a credential keeps it in the
config where it already lives, not copied into every dispatch record.

## Nesting and overlap (finding 7)

| Case | Rule |
|---|---|
| two grants, same canonical path | **refused** — duplicate |
| inner grant NARROWER than the one containing it (`read` inside `readwrite`) | **allowed** — this is least privilege and is the common case |
| inner grant WIDER than the one containing it (`readwrite` inside `read`) | **refused** — contradictory; the caller must say which they mean |
| working directory inside a granted workspace | allowed; they are different fields answering different questions |

## Bounds (finding 9)

Both the grant count and the **total generated argument bytes** are capped, and
the byte cap is the binding one — a single grant with a pathological path can
exceed it where ten ordinary grants would not. Exceeding either is refused at
the wire, before resolution.

## Refusals

**At config load:** a template with no `{path}`; a template that could produce
an argument containing a NUL.

**At dispatch, before any task content is disclosed:** grant count or argv bytes
over cap; a duplicate path; a contradictory nesting; a path that does not
resolve or is not a directory; an `access` for which the row declares no
template at all.

## The working-directory descriptor

Resolution opens the directory (`O_DIRECTORY`), holds the descriptor, and the
spawn uses `posix_spawn_file_actions_addfchdir_np`. The path is never used
again after resolution, so replacing the directory afterwards cannot redirect
the worker.

**Spike required** before this is planned: whether `addfchdir_np` behaves under
`POSIX_SPAWN_CLOEXEC_DEFAULT`. `fchdir` runs before `exec`, so it should, but
this is the one assumption the design rests on and it is cheap to prove.

## What this build does not do

- It does not confine a CLI worker, and no longer has a field that discusses
  confinement.
- It does not verify that an agent honoured any argument it was handed.
- It does not define or reserve enforcement. That is separate work with its own
  threat model and its own review.

## For round 3

1. Does splitting `workingDirectory` from `workspaces` actually close finding 1,
   or is there still a path by which argv can move the worker?
2. Is deleting the confinement field right, or does its absence now read as "no
   confinement question exists"?
3. Is the narrower-inside-broader nesting rule decidable in every case — what
   about symlinks that make nesting non-obvious?
4. Does recording the template *key* instead of argv actually remove the secret
   surface, or just relocate it?
5. Is `not-attempted` sufficient, or are there partial-delivery states between
   it and success?
6. Is this now small enough to build? If not, name the single first change.
