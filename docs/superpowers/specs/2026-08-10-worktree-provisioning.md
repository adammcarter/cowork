# Provisioning a directory per dispatch, and reclaiming it again

**This feature deletes directories.** Every rule below exists to stop it deleting
one it did not create, and where a rule was measured rather than reasoned, the
measurement is beside it.

ADR 027 is the accepted record and this builds it. Where the two disagree the ADR
wins — and revision 1 disagreed with it in one place, which is finding 8 below.

**Revision 2**, after an adversarial round returned thirteen findings. What each
one changed is the table at the end.

## The frame, decided by the user 2026-08-10

| | |
|---|---|
| Where a provisioned directory lives | under cowork's own root. The caller does not choose |
| What cowork may reclaim | only inside that root, and only what it created |
| Git | **not cowork's.** A separate document describes the sugar layer |
| While this is being built | every test and every trial runs in a throwaway directory |

The location is not a caller argument. A caller-named path puts back the whole
class of accidents — a path that resolves somewhere real, a symlink, a rename
between the check and the removal — and the refusal can be made on the path
alone, before identity is consulted, when cowork owns the root.

## Three things measured before designing anything

Run in a temp directory, discarded. The script is gone; the answers are these.

**1 · `git worktree add` wants its target MISSING or EMPTY.** A non-empty
existing directory is refused. So cowork creating an empty directory composes
with a caller turning it into a worktree — the split ADR 027 clause 11 draws, now
a measured fact rather than an assumption.

**2 · A PATH IS NOT AN IDENTITY.**

```
  at creation      dev=16777230 ino=25527310
  after a swap     dev=16777230 ino=25527312
```

A directory renamed away and replaced by one of the same name is a different
inode wearing the same path. A descriptor held from creation still names the
original — measured true.

**3 · `O_NOFOLLOW` refuses a symlinked final component** where a plain open
follows it into real data. One flag, and it is the difference between removing a
scratch directory and removing a repository.

## DETACH, THEN DELETE — and this is the whole design

Revision 1 said: check the identity, then remove. The adversary's first finding
killed it, and it is the finding worth reading twice:

> *the validated inode is not atomically the directory entry that gets removed.*

A descriptor keeps the inode ALIVE. It does not make a later unlink conditional
on the name still meaning that inode. Verify at time T, unlink at T+1, and
anything that replaced the name in between is what gets deleted. Holding a
descriptor felt like ownership and proved only existence.

So cowork never deletes in place. It **detaches first**:

```
  1  renameat(rootfd, "<id>", rootfd, "reclaiming/<id>-<nonce>")
     ONE atomic operation, relative to the root descriptor cowork holds.
     After it returns, that tree is at a name cowork minted this instant
     and nothing else has ever known.

  2  delete the quarantined tree, descriptor-relative, at leisure.
     There is no longer a race to lose: no other process has the name.
```

The rename is the safety. Everything before it is a check that can go stale;
after it, nothing can be substituted, because substitution needs a name to
substitute at.

It also answers the restart problem for free. `reclaiming/` holds only trees
cowork detached, so a startup sweep of that directory is safe **by construction**
rather than by proof — no identity to re-establish, no descriptor to recover.

## The two operations are not the same operation

Finding 8: revision 1's containment gate made ADR 027 clause 7 impossible.
Clause 7 requires a dispatch refused BEFORE the worker starts to leave no
directory behind; a containment gate would have retained it, because containment
of a worker that never existed is `unchecked` for ever.

```
  ROLLBACK    provisioning failed, NO WORKER WAS EVER SPAWNED.
              The proof is cowork's own: it never called spawn.
              Containment is irrelevant and is not consulted.
              Detach and delete immediately.

  TEARDOWN    the worker ran and the dispatch reached a terminal state.
              Containment is the whole question, and every gate applies.
```

Two names because they are two proofs. Conflating them is what made the spec
contradict the record it was built from.

## The gates on TEARDOWN, in order, and why the order

Each is a refusal, and a refusal always keeps the directory. Losing a scratch
directory costs a rerun; removing the wrong one costs work nobody gets back, and
that asymmetry decides every case.

1. **Under cowork's root** — resolved and compared before anything is opened. A
   path that is not is refused without a single syscall against it.
2. **The root descriptor is cowork's own**, held from start-up, opened
   `O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC`. Finding 3: `O_NOFOLLOW` on
   the TARGET says nothing about the components above it, so the root is what
   must be held, and every step below is relative to it.
3. **Containment is neither `fault` nor `unchecked`.** Clause 5, and finding 9
   sharpens it: this is not proof of idleness, it is the absence of a known
   fault, and the wording must not claim more.
4. **The ending is one teardown runs on** — `succeeded` by default, and the
   caller's widened set recorded with the dispatch (clause 4, finding 10).
5. **No unresolved evidence is held there** — retained output, an unreadable
   ending, an unsettled containment result each hold it (clause 9).
6. **The transition to reclaiming is exclusive.** Finding 5: the five checks
   above are not safe as independent reads. One dispatch record moves to
   `reclaiming` once, under the same lock every other record mutation takes, and
   the detach happens on the winner.

Only then, the rename. Only then, the delete.

## Crash consistency

Finding 11. A crash mid-delete leaves a partial tree under `reclaiming/`, and
that is a state cowork can read without guessing: anything under `reclaiming/`
is, by construction, already detached and already condemned. The startup sweep
finishes the job. A crash between check and rename leaves the directory in place,
which is the safe side of the only door that matters.

## The caller's teardown command

Finding 7: revision 1 dropped it. ADR 027 clause 3 is explicit — teardown is a
command the CALLER supplies, run by the supervisor as argv under ADR 007's rules,
never through a shell, never authored or edited by cowork. Clause 8: a non-zero
teardown is its own settlement fact with its diagnostics, and it never changes
the worker's outcome.

So the order is the caller's command first, and cowork's reclaim after it — and a
failing command does not stop the reclaim, because the directory is cowork's
either way. It is recorded, not obeyed.

## What ships, and what does not

Finding 12 is the one to be honest about. Containment is `unchecked` on every
dispatch today, so gate 3 refuses every teardown. Shipping provisioning alone
would grow directories with nothing to remove them.

```
  SHIPS       provisioning · rollback on a pre-spawn refusal · the reclaiming
              protocol · the startup sweep of reclaiming/
  DOES NOT    teardown after a successful run — gated off until containment
              exists, and stated in the row rather than discovered
```

That is coherent because rollback needs no containment, and the sweep reclaims
anything a crash left behind. What it does not do is clean up after a worker that
ran, and until containment lands, a directory per successful dispatch accumulates
under the root. Said here so it is a known cost rather than a surprise.

## What it will not do

- **No caller-named location.** The first thing to revisit if the root is too rigid.
- **No git.** Cowork makes an empty directory; making it a worktree is somebody
  else's command. The sugar layer is its own document.
- **No branch, remote or repository state** (clause 11).
- **No claim of confinement.** ADR 014 clause 3 stands: a workspace is a
  current-working-directory grant, and the worker can still write anywhere the
  user can. Provisioning stops two cooperating agents colliding. It is not a
  sandbox and nothing here says otherwise.

## The throwaway rule, while this is being built

Every test, trial and demo runs against a staged fixture in a temp directory.
Nothing points at a real repository, and the canary `/tmp/cowork-must-not-exist`
is asserted absent before and after any test that removes anything.

## Round 1 · what changed

| Finding | Outcome |
|---|---|
| 1 · validated inode is not the entry that gets removed | **Taken, and it became the design.** Detach by atomic rename first, delete the quarantined tree after |
| 2 · creation-to-open race in "the descriptor it created it with" | **Taken.** The rename removes the window; there is nothing to re-open |
| 3 · `O_NOFOLLOW` on the target does not protect the components above it | **Taken.** The ROOT descriptor is held from start-up and everything is relative to it |
| 4 · recursive deletion unspecified below the top level | **Taken.** Descriptor-relative walk, `openat` down and `unlinkat` back up, after detachment |
| 5 · five gates are not safe as independent checks | **Taken.** One exclusive transition to `reclaiming` under the existing record lock |
| 6 · the descriptor cannot survive a restart | **Taken.** Teardown authority is process-lifetime; after a restart only the `reclaiming/` sweep runs, which needs no descriptor |
| 7 · the caller-declared teardown command was dropped | **Taken.** Restored, run as argv, its failure recorded and never obeyed |
| 8 · the containment gate makes clause 7 rollback impossible | **Taken, and it was a contradiction with the ADR.** Rollback and teardown are separate operations with separate proofs |
| 9 · "not fault or unchecked" is not proof of idle | **Taken**, in the wording |
| 10 · the widened ending set was missing | **Taken.** Recorded with the dispatch |
| 11 · crash consistency undefined | **Taken.** Anything under `reclaiming/` is already condemned; the sweep finishes it |
| 12 · provisioning without teardown grows unboundedly | **Taken as a stated cost**, not fixed — teardown needs containment, which is a separate slice |
| 13 · `ResolvedWorkspace` proves opened-by-cowork, not created-by-cowork | **Taken.** Provisioning records its own creation fact rather than reusing a resolution |
