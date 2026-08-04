# Workspace grants — design v4, after round 3

Three rounds, three no-builds, and **the same defect every time**: the mechanism
was real and the words for it were stronger than the mechanism supported.

```
  v1   "declared"                 claimed obedience cowork never observed
  v2   "the first grant IS the    claimed authority two channels contradicted
        working directory"
  v3   "cannot override"          claimed a guarantee that ends at exec
```

v4 is written by applying that lens first and the findings second. Every claim
below is stated at the strength of the thing that establishes it, and no
stronger.

## Principles

1. Core dispatch takes an initial working directory and 0..n workspace
   requests, each a directory plus an access policy.
2. The config TOML decides how an agent is told. Cowork is glue. No per-agent
   code.

Sugar/provisioning is out of scope.

## The shape

```
dispatch {
  task:    "..."
  backend: "claude"

  initialWorkingDirectory: {          # REQUIRED, or explicit null
    path:   "~/repos/cowork-topic",
    access: "readwrite"               # ← carries access too, so the schema
  }                                   #   can be promoted to enforcement later
                                      #   without inventing a field (F9)

  workspaces: [                       # 0..n. ORDERED — this order is the argv
    { path: "~/repos/cowork",         #   order, and that is the only meaning
      access: "read" },               #   it has (F2)
  ]
}
```

## What cowork establishes, and the exact words for it

| Claim | Strength |
|---|---|
| the child's directory **at the moment `exec` began** | **established**, from the descriptor, reported after a successful spawn |
| where the worker is **at any later moment** | **not established, and not establishable.** The executable may `chdir`. Cowork has no reach past `exec` |
| that the worker honoured any workspace argument | **not established.** No mechanism |
| that the worker is confined | **no claim, no field.** Cowork does not confine a CLI worker |

`initial-cwd-at-exec` is the field name, because that is the whole of what it
means. **The words "cannot move", "cannot redirect" and "cannot override" are
deleted** and no equivalent replaces them. A `--cwd` denylist is explicitly
rejected: the same behaviour is reachable by another flag, an environment
variable, a wrapper, or no argument at all — so a denylist would buy the
appearance of a guarantee and none of one (F1).

`initialWorkingDirectory: null` does **not** mean "unconfined". It means
**cowork applied no directory-changing action**, and that is what the record
says (F6). Its delivery state is `none-applied`, which is a successful outcome
and not an absence.

## What the record carries

```
initial-cwd-at-exec: /Users/x/repos/cowork-topic
  requested-access: readwrite
  delivery:         descriptor
  outcome:          applied-at-exec

workspace: /Users/x/repos/cowork
  requested-access: read
  delivery:         workspace_read_args → ["--add-dir", "/Users/x/repos/cowork"]
  outcome:          passed
```

Round 3 found `delivery` was doing three jobs (F4). Split:

- **`delivery`** — the mechanism, and **the arguments cowork generated for THIS
  grant**, substituted. Not the full command line: a template key plus a path
  cannot reconstruct what was sent (F5), and the full argv would re-import the
  credential surface removing it was meant to close (F10). A grant's own
  arguments are the exact middle — reconstructable, and containing nothing from
  outside that grant.
- **`outcome`** — what became of the attempt: `applied-at-exec`, `passed`,
  `none-applied`, or `not-attempted`. **Written in the same record transaction
  as the spawn result**, so there is no window where a spawn has happened and
  the record cannot say so (F4).

## Overlap and nesting — the rules are deleted

Round 3, twice (F3, F7): cowork cannot establish precedence between two grants,
because precedence is whatever the backend does with the argv; and canonical
nesting is decidable only at resolution and mutable afterwards.

So cowork stops adjudicating. **The only refusal is two grants resolving to the
same canonical path** — that is a caller mistake with no defensible reading.
Nesting, in either direction, is recorded and passed through. Cowork reports
what was asked and what it sent; what the backend makes of two overlapping
directory arguments is the backend's business and cowork does not pretend to
know.

This is smaller and it is the honest position. The previous rule claimed to
enforce least privilege through argv, which argv cannot do.

## Bounds

Resolution determines the argument bytes, so the byte cap is checked **after
resolution and before disclosure**, not at the wire (F8). The grant count is
checked at the wire, because that one is knowable there.

## Refusals

**At config load:** a template with no `{path}`; a template that could produce
an argument containing a NUL.

**At dispatch, before any task content is disclosed:** grant count over cap;
generated argument bytes over cap (post-resolution); two grants on one canonical
path; a path that does not resolve or is not a directory; an `access` for which
the row declares no template at all.

## The descriptor

Resolution opens the directory `O_DIRECTORY`, holds it, and the spawn uses
`posix_spawn_file_actions_addfchdir_np`. This establishes the directory the
child is in when `exec` begins, and nothing after that.

**Spike required:** whether `addfchdir_np` behaves under
`POSIX_SPAWN_CLOEXEC_DEFAULT`.

## Known and unsolved, stated rather than fixed

- **Persisted canonical paths are a conditional disclosure surface** (F10).
  Removing raw argv stopped credential duplication; a path is still information
  about the user's machine. Not solved here; named so it is not discovered later.
- **Symlinks make two paths' relationship unstable between resolution and use.**
  Now harmless, because cowork no longer adjudicates nesting.

## For round 4

1. Does the "strength of the establishing mechanism" lens now hold everywhere,
   or is there a remaining adjective doing unearned work?
2. Is deleting the nesting rules right, or does passing overlap through create
   a worse failure than refusing it?
3. Is `outcome` in the spawn transaction sufficient to close the crash window?
4. Does `initialWorkingDirectory` carrying `access` genuinely leave room for
   enforcement later, or does it invent a field that will mean something else?
5. **Is this now small enough to build? If not: the single first change.**
