# Provisioning a directory per dispatch, and reclaiming it again

**This feature deletes directories.** Every rule below exists to stop it deleting
one it did not create, and where a rule was measured rather than reasoned, the
measurement is beside it.

ADR 027 is the accepted record and this builds it. Where the two disagree the ADR
wins.

**Revision 4.** Round 1 returned thirteen findings; round 2 returned NO-BUILD and
seven more, and the first of those is the one that matters:

> *the source race moved to `renameat`; it did not disappear.*

Revision 2 renamed the tree away to escape the verify/unlink window and then
treated arrival in `reclaiming/` as authority to delete. But `renameat` moves
whatever the name means AT THAT INSTANT — which, if a substitution already
happened, is a stranger's directory. The rename removed the race after itself and
left it entirely intact before itself. What each round changed is the table at
the end.

## The frame, decided by the user 2026-08-10

| | |
|---|---|
| Where a provisioned directory lives | under cowork's own root. The caller does not choose |
| What cowork may reclaim | only inside that root, and only what it created |
| Git | **not cowork's.** `2026-08-10-the-git-sugar-layer.md` describes what sits above |
| While this is being built | every test and every trial runs in a throwaway directory |

The location is not a caller argument. A caller-named path puts back the whole
class of accidents, and the refusal can be made on the path alone, before
identity is consulted, when cowork owns the root.

**The tool surface (revised 2026-08-11, workspace union).** Provisioning is no
longer a boolean beside the workspace — it IS a workspace value. `dispatch`'s
`workspace` is a three-branch union: `null` (no directory action), the exact
string `"provisioned"` (cowork makes the fresh directory under its own root —
everything this spec describes), or an absolute path beginning `/` (a caller
grant). The branches are disjoint by construction — `"provisioned"` does not
start with `/` — so the old caller-named-plus-provision contradiction is
unrepresentable rather than refused. Any other string is refused in its place:
relative and `~` paths are not expanded. The `provision` key is deleted and a
request still carrying it fails at the declared-keys gate by name. `list`'s
workspace filter keeps its own three-shape contract (omitted, null, exact
path) and refuses the reserved token `"provisioned"`, which selects dispatch
behaviour and is never a stored path.

## Three things measured before designing anything

Run in a temp directory, discarded.

**1 · `git worktree add` wants its target MISSING or EMPTY.** A non-empty
existing directory is refused, so cowork creating an empty directory composes
with a caller turning it into a worktree — the split ADR 027 clause 11 draws.

**2 · A PATH IS NOT AN IDENTITY.**

```
  at creation      dev=16777230 ino=25527310
  after a swap     dev=16777230 ino=25527312
```

A directory renamed away and replaced is a different inode wearing the same path.

**3 · `O_NOFOLLOW` refuses a symlinked final component** where a plain open
follows it into real data.

## The threat is a same-UID process, and that is not hypothetical

ADR 014 clause 3: a workspace is a working-directory grant, not a sandbox. The
workers cowork spawns run as the user and can write anywhere the user can —
including cowork's own root. So "another process substitutes the directory" is
not an attacker story, it is a worker doing something ordinary and wrong.

Against a same-UID adversary there is no perfect guard: it can chmod the root
back, and no mode bit holds. The design goal is therefore not "impossible" but
**never delete the wrong thing** — degrade to refusing, loudly, and never to
deleting.

## The repo already knew this, and wrote down why it does not scale

`Standing.swift:361` removes a single file cowork created, through a held
descriptor, and says plainly what that does not buy:

> *macOS has no `funlinkat`, so there is no way to name an INODE in a removal —
> the identity is compared and then one component is unlinked, and those are two
> syscalls. A worker that replaced the name in the instant between them would
> have its replacement removed.*

That is the same window round 2 found, accepted deliberately, because the blast
radius is one temporary file. Point the same primitive at a recursive directory
removal and the identical window costs a whole tree. So the precedent is real,
the reasoning behind it is sound, and it is exactly why this feature cannot
simply reuse it — which is what quarantine-first exists to fix.

Worth knowing before building: **`renameat` and `unlinkat` on directories are new
to this codebase.** `Standing.swift` is the only descriptor-relative removal that
exists, and it removes files. Nothing here is a reuse.

## THREE NAMES, AND THE ORDER IS THE DESIGN

```
  <root>/<id>                       LIVE        the worker's directory
        │  renameat, one atomic step, relative to held root descriptor
        ▼
  <root>/quarantine/<id>-<nonce>    DETACHED    identity NOT yet established.
                                                Whatever was at <id> is here now
                                                — possibly a stranger's tree.
        │  fstat the quarantined directory, compare against the dev/ino cowork
        │  recorded when it CREATED the directory
        ▼
  <root>/reclaiming/<id>-<nonce>    CONDEMNED   proven cowork's own, and a
                                                fsynced record says so
        │
        ▼  descriptor-relative delete: openat down, unlinkat back up
```

The rename comes FIRST because it is the only thing that stops substitution: once
the tree sits at a name minted this instant, nothing else has ever known it. The
verification comes SECOND because that is the first moment a verification can
still be true when the deletion happens. Revision 2 had these the wrong way round
and that was the whole of the NO-BUILD.

**If the identity does not match**, cowork has just moved a directory that was not
its own. It does not delete it. It renames it back, reports the mismatch as a
fault against the dispatch, and never reclaims that name again in this process.
Moving a stranger's directory and saying so is bad; deleting it is unrecoverable,
and the whole design is the trade between those two.

## Measured, driving revision 3's protocol against a real filesystem

Round 3 could not be run — Albus went unreachable mid-request. Its questions were
empirical, so they were answered by measurement instead, in a temp directory.

```
  1 honest case      provision -> detach -> identity matches -> condemn -> gone
  2 THE ATTACK       name swapped before the detach:
                       identity in quarantine matches creation ...... NO
                       therefore condemned .......................... NO
                       the stranger's work survived ................. YES
  3 rename-back      onto a name re-taken by a NON-EMPTY directory .. refused (ENOTEMPTY)
  4 cross-device     renameat across volumes ....................... refused (EXDEV)
                     a mount inside the tree changes st_dev ........ yes (…230 -> …245)
  5 the root         same-device rename OUT of the root ............ SUCCEEDED
```

**Line 2 is the design working.** The substitute is detached, fails the identity
check in quarantine, is never condemned, and goes back where it was.

**Line 3 was nearly a hole.** A rename onto a NON-empty directory refuses, which
is why the repair looked safe — but POSIX lets a directory rename replace an
EMPTY one, and that measured true here:

```
  plain renameat onto an EMPTY dir ......... SUCCEEDED, clobbers it
  renameatx_np + RENAME_EXCL on the same ... refused (EEXIST)
  RENAME_EXCL onto a free name ............. SUCCEEDED, normal path unaffected
```

So **every rename in this protocol carries `RENAME_EXCL`** — the detach, the
promote, and the repair. It removes the last check-then-act pair in the design:
the destination is not tested for emptiness and then written, it is claimed or
refused in one syscall. If the repair is refused, the tree stays in quarantine,
is never deleted, and is reported.

**Line 5 is a limitation, not a bug, and it is stated rather than hidden.** A
same-device rename can move a provisioned tree clean out of cowork's root, and no
descriptor stops it — the root is a convention cowork enforces on itself, not a
boundary the kernel enforces on anyone else. A worker that does this leaves
`<id>` naming nothing, so the reclaim finds ENOENT and does nothing, which is
safe. What it is not is complete: **cowork cannot guarantee it reclaims
everything it created.** ADR 014 clause 3 already says why — this is not a
sandbox.

## The two subdirectories are capabilities, not paths

`quarantine/` and `reclaiming/` are opened once at start-up —
`O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC`, relative to the root
descriptor — and every operation afterwards is relative to those descriptors.
Neither is ever resolved by name again. Finding 2 of round 2: an intermediate
component that gets re-resolved is an intermediate component that can be
redirected, and `O_NOFOLLOW` on the final component says nothing about it.

**Cross-device rename fails closed** — and measured, the kernel already does it:
`EXDEV`, refused. Cowork adds nothing but the rule that there is never a
copy-and-delete fallback, because a copy loses the identity the whole protocol is
built on, and a delete after a copy is a delete by name.

**The recursive delete does not cross a mount boundary** — and this is a
different case from the one above, which is easy to conflate. A rename moves a
directory ENTRY, not its contents, so a tree with a volume mounted somewhere
inside it detaches perfectly happily; the boundary is only reached when the
delete descends into it. So each directory descended into is compared against
the quarantine root's `st_dev`, and a different device is a refusal rather than
a descent.

```
  provisioned dir ON another volume ....... the DETACH fails (EXDEV)
  a volume mounted INSIDE the tree ........ the detach SUCCEEDS;
                                            the DESCENT must refuse
```

Both end at `.refusedBoundary`, by two different routes, and a test that only
covers the first proves nothing about the second.

## Nothing is authority except a fsynced record

Membership in `reclaiming/` is not proof of anything — a same-UID process can put
a directory there too. So condemnation is a record, not a location:

```
  1  write and fsync the condemnation record naming <id>-<nonce>
  2  rename quarantine/<id>-<nonce> -> reclaiming/<id>-<nonce>
  3  delete
```

Record before action, always. A crash between 1 and 2 leaves a record naming an
entry that is not there, which the sweep reads as already done. A crash between 2
and 3 leaves an entry a record names, which the sweep finishes. **The startup
sweep deletes an entry under `reclaiming/` if and only if a record names it** —
an unrecorded entry there is left alone and reported, because cowork cannot tell
whose it is.

### And a tree stranded in `quarantine/` by a crash

Found by re-reading this spec whole after four revisions, not by a review round.
The rule above covers `reclaiming/` and says nothing about the window before it:
a crash between the detaching rename and the condemnation record leaves a tree
sitting in quarantine that nothing describes. It cannot be deleted — it was never
proved cowork's — and it cannot simply be put back, because its original name may
be occupied by now.

It does not need a new rule, because the evidence already exists. **The
provisioning record carries the creation identity durably**, written before the
directory existed. So the sweep does in quarantine exactly what the live path
does:

```
  fstat the quarantined tree, compare to the provisioning record's identity

    MATCH      it is cowork's. Condemn it and delete it, same as ever.
    MISMATCH   cowork detached a stranger's tree and died before repairing.
               Put it back if RENAME_EXCL can claim the original name;
               otherwise leave it exactly where it is. Never delete it.
               Report either way — this is a fault, not housekeeping.
```

Which means the durable creation identity is doing two jobs: it makes rollback
survive a restart, and it makes a stranded quarantine entry classifiable instead
of a permanent mystery.

## The two operations are not the same operation

```
  ROLLBACK    provisioning failed, NO WORKER WAS EVER SPAWNED.
              Containment is irrelevant and is not consulted.

  TEARDOWN    the worker ran and the dispatch reached a terminal state.
              Containment is the whole question, and every gate applies.
```

ADR 027 clause 7 requires a pre-spawn refusal to leave nothing behind, and a
containment gate would retain it for ever, because containment of a worker that
never existed is `unchecked`. Two proofs, so two operations.

**And rollback's proof has to be durable** (round 2, finding 5). "Cowork knows it
never spawned" dies with the process. So the record is written and fsynced BEFORE
the directory is created, and moves to `spawned` only after the spawn returns.
After a restart, a record still at `provisioned` is durable proof that no worker
was launched — and a record at `spawned` is proof that one was, which is exactly
the case rollback must refuse.

## The gates on TEARDOWN

Each is a refusal, and a refusal always keeps the directory. Losing a scratch
directory costs a rerun; removing the wrong one costs work nobody gets back.

1. **Under cowork's root** — resolved and compared before anything is opened.
2. **Every step relative to a held descriptor**, never a re-resolved path.
3. **Containment is neither `fault` nor `unchecked`** (clause 5). This is the
   absence of a known fault, not proof of idleness, and it must not claim more.
4. **The ending is one teardown runs on** — `succeeded` by default, plus the
   caller's widened set recorded with the dispatch (clause 4).
5. **No unresolved evidence is held there** — retained output, an unreadable
   ending, an unsettled containment result each hold it (clause 9).
6. **The transition is exclusive**: one record moves to `reclaiming` once, under
   the same lock every other record mutation takes.

Round 2's finding 4 — a worker holding a descriptor into the tree can keep
writing after detachment, without ever knowing the new name — is not closed by
any of this. It is closed by containment, which is gate 3, which is why teardown
does not ship in this slice.

## The caller's teardown command

ADR 027 clause 3: teardown is a command the CALLER supplies, run as argv under
ADR 007's rules, never through a shell, never authored by cowork. Clause 8: a
non-zero teardown is its own settlement fact with its diagnostics, and it never
changes the worker's outcome. The caller's command runs first, cowork's reclaim
after it, and a failure does not stop the reclaim — it is recorded, not obeyed.

## What ships, and what does not

```
  SHIPS       provisioning · the durable provisioned/spawned record ·
              rollback on a pre-spawn refusal · quarantine → verify →
              condemn → delete · the recorded startup sweep
  DOES NOT    teardown after a successful run — gated off until containment
              exists, and stated in the row rather than discovered
```

Coherent because rollback needs no containment and no worker holds a descriptor
before spawn. What it does not do is clean up after a worker that ran: until
containment lands, a directory per successful dispatch accumulates under the
root. Said here so it is a known cost rather than a surprise.

## What it will not do

- **No caller-named location.** The first thing to revisit if the root is too rigid.
- **No git.** The sugar layer is its own document.
- **No branch, remote or repository state** (clause 11).
- **No claim of confinement.** ADR 014 clause 3 stands. Provisioning stops two
  cooperating agents colliding. It is not a sandbox and nothing here says so.

## The throwaway rule, while this is being built

Every test, trial and demo runs against a staged fixture in a temp directory.
Nothing points at a real repository, and the canary `/tmp/cowork-must-not-exist`
is asserted absent before and after any test that removes anything.

## Rounds

**Round 1 — thirteen findings, all taken.** 1 became detach-then-delete (since
superseded). 3: the ROOT descriptor is held, not the target's. 4: descriptor-
relative walk. 5: one exclusive transition under the record lock. 7: the caller's
teardown command restored. 8: rollback and teardown split — a contradiction with
clause 7 that revision 1's own gate created. 9: wording, "absence of fault" not
"idle". 10: widened ending set recorded. 12: unbounded retention taken as a
stated cost, not fixed. 13: provisioning records its own creation fact.

**Round 3 — not run.** Albus went unreachable mid-request and stayed that way.
Its five questions were empirical, so they were measured instead (above): the
attack path was driven end to end, the repair path was found to clobber an empty
directory and closed with `RENAME_EXCL`, and the root was confirmed not to be a
kernel boundary. Worth re-running when Albus is back, against revision 4 rather
than revision 3.

**Round 2 — NO-BUILD, seven findings.**

| Finding | Outcome |
|---|---|
| 1 · the race moved to `renameat` rather than disappearing | **Taken, and it re-ordered the design.** Rename into an UNVERIFIED quarantine, verify there, then condemn. Verification now happens where it can still be true at deletion |
| 2 · `reclaiming/` is an unchecked intermediate path | **Taken.** Both subdirectories are descriptors held from start-up, never re-resolved |
| 3 · the sweep has no durable proof an entry was condemned | **Taken.** A fsynced record is the only authority; an unrecorded entry is left alone and reported |
| 4 · a retained handle can mutate the detached tree | **Taken as the reason teardown does not ship.** Only containment closes it, and containment is gate 3 |
| 5 · rollback's "never spawned" proof is not durable | **Taken.** The record is fsynced before the directory exists and moves to `spawned` after the spawn returns |
| 6 · the transition is not crash-atomic with the rename | **Taken.** Record first, then act, in that order, and both crash windows resolve safely |
| 7 · no mount-boundary rule on the recursive delete | **Taken.** `st_dev` compared at every descent; a different device is a refusal |
