# The git sugar layer — what sits above provisioning, and why it is not cowork

Asked for at framing, 2026-08-10: *"there should be another ADR or docs on the
sugar layer that manages the git level."* This is the doc. It is deliberately
not an ADR, because nothing here is decided yet — the decision that IS made is
ADR 027 clause 11, and this describes what that clause pushes outside.

## The line ADR 027 draws

```
   ┌─────────────────────────────────────────────────────────┐
   │  SUGAR LAYER          knows about git.                   │
   │                       branch names, base refs, remotes,  │
   │                       "add a worktree", "remove it"      │
   └──────────────────────────┬──────────────────────────────┘
                              │  a workspace path, and
                              │  argv for setup and teardown
   ┌──────────────────────────▼──────────────────────────────┐
   │  COWORK               knows about directories.           │
   │                       makes an empty one, runs the       │
   │                       caller's argv in it, reclaims it   │
   └─────────────────────────────────────────────────────────┘
```

Cowork's half is small on purpose. It creates an empty directory under its own
root, hands the path to the worker, runs whatever setup and teardown argv the
caller declared, and reclaims the directory when it is safe to. It never parses a
branch name, never reads `.git`, and never learns what a worktree is.

The measured fact that makes the split work: **`git worktree add` accepts a
target that is missing or EMPTY, and refuses one with anything in it.** So
"cowork makes an empty directory" and "the caller turns it into a worktree"
compose without either side knowing the other's rules.

## Why the split, rather than cowork just running git

Three reasons, in the order they matter.

**Blast radius.** Cowork deletes directories. Every rule in the provisioning spec
exists to stop it deleting one it did not create, and every one of them is
expressible in terms of inodes, descriptors and its own root. Add git and the
question stops being "did I create this directory" and becomes "is this a
worktree, is it clean, does it have unpushed commits, is its branch merged" —
questions with no safe local answer, attached to an operation that destroys work.

**Cowork does not know what the work is for.** A worktree whose branch is
unmerged is either a disaster to delete or exactly what you meant to throw away,
and the difference lives entirely in the caller's head.

**Git is one option.** Jujutsu, a plain copy, a container mount, nothing at all.
A cowork that speaks git has picked one and made the rest awkward.

## What the sugar layer would have to do

Sketched, not specified — it does not exist and nothing depends on it yet.

| | |
|---|---|
| Choose the branch | from the task, the ticket, or the caller. Cowork never sees it |
| `git worktree add` | into the empty directory cowork provisioned |
| Decide what "done" means | merged? pushed? abandoned? Only the caller knows |
| `git worktree remove` | as the teardown argv cowork runs, before it reclaims |
| Handle git's own refusals | dirty tree, locked worktree, missing base ref |

It talks to cowork through the two channels ADR 027 already defines: a setup
command run in the provisioned directory, and a teardown command run before
reclaim. Both are argv under ADR 007 — never a shell, never authored by cowork.

## What it must never assume

- **That cowork will refuse to reclaim on its behalf.** Cowork's gates protect
  COWORK's invariant — it only removes what it made. They are not a review of
  whether the work inside was worth keeping. If the sugar layer wants unpushed
  commits to block removal, the sugar layer's teardown command has to say so.
- **That a failing teardown stops the reclaim.** ADR 027 clause 8: a non-zero
  teardown is recorded as a settlement fact and does not change the outcome, and
  the directory is cowork's either way. A `git worktree remove` that fails leaves
  git's admin entry stale and the directory gone. Pruning that is the sugar
  layer's job.
- **That the workspace is confined.** ADR 014 clause 3: a workspace is a
  working-directory grant, not a sandbox. A worker handed a provisioned worktree
  can still write to the main checkout, and provisioning does nothing about it.

## Where it should live

Not in cowork. The natural home is the thing that already decides what work
exists — a `/implement`-style command, or a thin CLI beside cowork. It composes:
`dispatch` with a provisioned workspace and two argv strings is the whole
interface, and anything that can produce those two strings is a valid sugar
layer.
