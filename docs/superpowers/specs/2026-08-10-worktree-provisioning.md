# Provisioning a directory per dispatch, and removing it again

**This feature deletes directories.** Every rule below exists to keep it from
deleting one it did not create, and where a rule was measured rather than
reasoned, the measurement is beside it.

ADR 027 is the accepted record and this builds it. Nothing here re-decides it;
where the two disagree the ADR wins.

## The frame, decided by the user 2026-08-10

| | |
|---|---|
| Where a provisioned directory lives | under cowork's own root. The caller does not choose |
| What cowork may remove | only inside that root, and only what it created |
| Git | **not cowork's.** A separate document describes the sugar layer |
| While this is being built | every test and every trial runs in a throwaway directory |

The location is not a caller argument in this slice. A caller-named path would
put the whole class of accidents back — a path that resolves somewhere real, a
symlink, a rename between the check and the removal — and the removal can be
refused on the path alone, before identity is even consulted, if cowork owns the
root. That refusal is the cheapest safety there is and it is worth the
inflexibility.

## Three things measured before designing anything

Run in a temp directory, discarded. The script is gone; the answers are these.

**1 · `git worktree add` wants the directory to be missing OR empty.**

```
  non-empty existing   refused
  EMPTY existing       accepted
  missing              accepted
```

So cowork creating an empty directory is compatible with a caller turning it
into a worktree afterwards — which is exactly the split ADR 027 clause 11 draws,
and it is now a measured fact rather than an assumption.

**2 · A PATH IS NOT AN IDENTITY.**

```
  at creation      dev=16777230 ino=25527310
  after a swap     dev=16777230 ino=25527312
  identity holds:  False
```

A directory renamed away and replaced by a new one of the same name is a
different inode wearing the same path. Anything that removes by path alone would
remove the replacement. A descriptor held from creation still names the
original — measured true — so the descriptor, not the name, is what cowork must
carry.

**3 · `O_NOFOLLOW` is what stops a symlinked target.**

```
  plain open      FOLLOWED the symlink into real data
  with NOFOLLOW   refused (Too many levels of symbolic links)
```

A symlink standing where the provisioned directory should be resolves silently
into whatever it points at. One flag is the difference between removing an empty
scratch directory and removing somebody's repository. The credential-file work
already reached this conclusion for a different file; this reaches it again by
measurement rather than by recall.

## What cowork does

```
  PROVISION   creates <root>/<dispatch-id>/ and keeps the descriptor it
              created it with. The name is cowork's, from the identifier
              it just minted, so no caller string reaches the filesystem.

  RUN         the worker starts there, exactly as a caller-supplied
              workspace does. ADR 014 is unchanged: this is a
              current-working-directory grant and NOT a sandbox.

  REMOVE      only on the endings ADR 027 clause 4 names, only through the
              descriptor, and only after every gate below.
```

## The gates on removal, and what each one stops

Every one of these is a refusal to remove, and a refusal always keeps the
directory. Losing a scratch directory costs a rerun; removing the wrong one
costs work nobody can get back, so the asymmetry decides every case.

1. **The path is under cowork's root**, resolved and compared before anything
   else. A path that is not is refused without opening it.
2. **The descriptor is the one from creation.** Cowork re-opens with
   `O_NOFOLLOW` and compares device and inode against what it recorded. A
   mismatch is the swap measured above.
3. **Containment is not `fault` or `unchecked`.** ADR 027 clause 5: cowork does
   not delete a directory it cannot prove is idle. Containment is *always*
   `unchecked` today, so in practice **nothing is removed at all until that is
   built** — said plainly here rather than discovered as a surprise.
4. **The ending is one teardown runs on.** Default `succeeded` alone; every
   other ending keeps the directory because each is a state somebody may need to
   look at.
5. **No unresolved evidence is held there** — retained output, an unreadable
   ending, an unsettled containment result each hold the directory (clause 9).

## What it will not do

- **No caller-named location.** Deliberate, and the first thing to revisit if the
  root proves too rigid.
- **No git.** Cowork creates an empty directory; making it a worktree, a clone or
  a scratch space is a command somebody else supplies. The sugar layer that does
  that is its own document.
- **No branch, remote or repository state**, per clause 11.
- **No recursive delete of anything it did not create.** A provisioned directory
  whose contents cowork did not put there is still cowork's to remove — it made
  the directory — but the rule that gets it there is ownership of the DIRECTORY,
  never a judgement about what is inside it.

## The throwaway rule, while this is being built

Every test, every trial, every demo runs against a staged fixture in a temp
directory. Nothing points at a real repository, and the canary
`/tmp/cowork-must-not-exist` is asserted absent before and after any test that
removes anything.
