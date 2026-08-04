# Workspace grants — design v2, after round 1

cowork-v2, branch `milestone-1-skeleton`. Round 1 returned **no-build** with 11
findings. This is the rewrite. It is deliberately smaller than v1: most findings
were answered by **removing** something rather than specifying it better.

## Two principles this is built on

1. **Core dispatch takes 0..n workspaces**, each a directory plus an access
   policy (`read` or `readwrite`).
2. **The config TOML deals with how an agent is told.** Cowork is the glue
   between that file and the worker process, and nothing else. No per-agent
   code, ever.

The worktree/provisioning sugar layer is **out of scope**. This document is the
core only.

## What v1 got wrong, and what was cut

| Round 1 finding | Answer in v2 |
|---|---|
| 1 · `declared` is transport evidence, not a confinement strength | **The ladder is gone.** Three separate fields, and `confinement` has exactly one value today: `none` |
| 3, 4 · `atLeast` preserves the downgrade; ill-typed for mixed outcomes | **`atLeast` is cut.** It gated on a value that is always `none`, so it could only ever refuse everything or nothing |
| 10, 11 · `enforced` is an absolute claim with no threat model | **`enforced` is not defined.** It is not a value, not a key, not a promise. It is future work with its own review |
| 5 · no answer for the one working directory | Stated rule: **the first grant is the working directory** |
| 7 · overlapping/duplicate grants have no policy | **Refused.** Ambiguity is a caller error, not something to resolve silently |
| 9 · unbounded list is a DoS surface | **Capped**, and the cap is refused at the wire |
| 2 · a row can widen what is passed while status shows the narrower request | The record carries **the argv actually passed**, not a summary of it |
| 6 · the path-swap race invalidates every recorded identity | Fixed here: hold the descriptor, `fchdir` the child |
| 8 · load-time validation is necessary but not sufficient | Both: template shape at load, path resolution at dispatch |

## The shape

```
dispatch {
  task:    "..."
  backend: "claude"
  workspaces: [                     # 0..n. REQUIRED — an empty list is an
    { path: "~/repos/cowork-topic", #   explicit admission of unconfined,
      access: "readwrite" },        #   never what you get by omission
    { path: "~/repos/cowork",
      access: "read" },
  ]
}
```

**The first grant is the worker's working directory.** A process starts in
exactly one place; the caller states which by ordering the list. An empty list
means unconfined, and the worker starts in cowork's own startup directory —
which is already today's documented behaviour.

## What `status` reports, and the three fields that replace the ladder

Round 1's central finding: one word was doing three jobs. Split:

```
workspace: /Users/x/repos/cowork-topic
  requested:  readwrite            what the CALLER asked for
  delivered:  --cwd <path>         what COWORK DID — the argv it actually
                                   passed, verbatim, not a summary
  confinement: none                what is ESTABLISHED
```

- **`requested`** is the caller's intent. Cowork records it and never
  reinterprets it.
- **`delivered`** is the only thing cowork can attest. It is the literal
  argument vector cowork substituted and passed, so a row that widens what it
  sends cannot be hidden behind a narrower-sounding request (finding 2). If the
  row declares no mechanism, this is empty and says so.
- **`confinement`** is what is actually established. **For every CLI backend in
  this build the value is `none`, always.** The worker is a separate process
  running as the same user; cowork stops nothing. There is no second value yet
  and none is proposed here.

`requested` and `delivered` are *description*. `confinement` is the only field
that would ever be allowed to gate a decision, and today it never can, because
it is a constant.

## How the config carries it

```toml
[cli.claude]
workspace_readwrite_args = ["--cwd", "{path}"]
workspace_read_args      = ["--add-dir", "{path}"]

[cli.opencode]
# declares neither. delivered: (nothing). confinement: none.
```

Cowork substitutes `{path}` with the resolved absolute path and passes the
result. It does not know what `--add-dir` means, that claude exists, or that any
of this confines anything. Identical machinery to the existing `task_delivery`,
`workspace_arguments`, `declare_args` and `verdict` keys.

**A row may widen what is passed. A row may never make a claim about
confinement**, because `confinement` is not derived from the config at all — it
is derived from what cowork itself did, and cowork does nothing.

## Refusals, and where each happens

**At config load** (where the file was written, not when a task is about to be
disclosed):

- a template with no `{path}` placeholder;
- a template whose substitution could produce an argument cowork cannot
  represent (a NUL).

**At dispatch, before any task content reaches a worker:**

- more grants than the cap;
- two grants resolving to the same canonical path — duplicate, refused;
- one grant's canonical path nested inside another's — ambiguous, refused;
- any path that does not resolve, or is not a directory;
- an `access` the backend's row declares no arguments for. **Refused rather
  than downgraded**: a `read` grant to a row with no `workspace_read_args` is a
  request cowork cannot carry, and carrying it silently is the downgrade round 1
  objected to.

That last rule is what `atLeast` was trying to be, without the extra field: the
caller learns at dispatch time that the backend cannot express what it asked
for, and nothing is disclosed.

## The path-swap fix (finding 6)

Today cowork resolves a path, records device+inode, and then starts the worker
**by path** — so a directory replaced in between is not noticed, and every
recorded identity is decorative.

v2 holds the descriptor from resolution through to spawn and gives the child
`posix_spawn_file_actions_addfchdir_np`. The swap becomes unreachable rather
than detected. **Needs a spike** — whether `addfchdir_np` survives
`POSIX_SPAWN_CLOEXEC_DEFAULT` (it should: `fchdir` runs before `exec`) is a
ten-minute throwaway.

Grants beyond the first have no descriptor to hold — they are only ever argv —
so their recorded identity is a snapshot at resolution time and is reported as
such rather than as a live guarantee.

## What this build does NOT do, stated plainly

- It does not confine a CLI worker. `confinement: none` is not a placeholder for
  a value that arrives later in this milestone; it is the whole vocabulary.
- It does not verify that an agent honoured the arguments it was handed, and has
  no mechanism to.
- It does not define, reserve, or gesture at `enforced`. Real enforcement — a
  spawn-time seatbelt profile, or an endpoint backend where cowork owns the file
  operations — is separate work with its own threat model and its own review.

## What the reviewer is asked to attack in round 2

1. Is `confinement: none` as a single-valued field honest, or is a field that
   can only say one thing worse than no field — does it *imply* a future value
   and thereby imply protection?
2. Does "the first grant is the working directory" hold up, or does ordering
   carry meaning callers will get wrong silently?
3. Is refusing overlap and nesting right, or does it make legitimate cases
   (a repo and a worktree inside it) impossible to express?
4. Does refusing an unexpressible `access` actually close the downgrade, or does
   it push callers to ask for less than they need so the dispatch goes through?
5. Is `delivered` — verbatim argv on the record — a disclosure risk in itself?
6. Does anything here foreclose real enforcement later, given it is now
   deliberately unspecified?
