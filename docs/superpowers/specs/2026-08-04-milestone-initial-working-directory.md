# Milestone: the initial working directory, delivered by descriptor

The buildable subset round 4 named. **Slice 2 — the `workspaces` argv surface —
is explicitly NOT in this milestone** and waits on a secret-safe receipt and
explicit name-race semantics.

## The claim this milestone rests on, and the evidence for it

Round 4 prescribed durable `launching`/`indeterminate` states. **This repo
already has them**, built and shipped on 2026-08-04. That claim is not asserted
here — the source is uploaded alongside this document so it can be checked
rather than believed. If it is wrong, this milestone is much larger than stated
and I want to know now.

What already exists:

- `launching` — a durable state written **before** any spawn, meaning launch
  UNCERTAINTY rather than progress. A cancellation committing before it prevents
  the spawn; one arriving after is settled at registration.
- A commitment marker written **outside** the record, after the record and its
  directory are flushed, so absent proof reads as uncertain and never as
  commitment.
- Ownership as a process-lifetime lease. A record whose owner died is
  reconciled: it ends `cancelled` with `owner-lost`, `containment: unchecked`,
  `sawEOF: unknown` — cowork's existing spelling of "indeterminate".
- Workspace resolution that expands `~`, canonicalises, resolves symlinks,
  proves the target is a directory, and records device+inode.

## LOCKED — round 5 outcome and the owner's decision

Round 5 checked the claims against the source. Most held: `launching` is
installed under the cross-process record lock before authorisation, `spawned`
accepts only a `launching` record, registration orders containment when an
ending wins, the commitment marker is genuinely external and
generation-specific, and owner-loss is an honest `indeterminate` because it
surfaces the whole tuple and never claims a worker was observed exiting.

**One claim was destroyed, and it is load-bearing: "durable" is unearned.**

1. `Registry.authorizeLaunch` converts `.installedButNotFlushed` into
   `.proceed(durability: .uncertain)`, so a task can be disclosed to a worker
   from a record whose flush FAILED. Written on 2026-08-04 reasoning about
   visibility — the record is renamed into place so a reader already sees
   `launching`. The right frame is irreversibility: disclosure cannot be taken
   back, so it must not rest on a weaker proof than the record itself.
   **`.installedButNotFlushed` must never mint a launch token.**
2. The flush primitive is plain `fsync` (`FileSystemDispatchRecords.swift:620`),
   with no `F_FULLFSYNC` anywhere, while the surrounding comments describe
   surviving a power cut. On macOS `fsync` does not guarantee the drive
   physically wrote.

**Measured on the owner's machine before deciding**, 200 iterations, record
write plus directory flush:

```
  fsync       median 0.122 ms   p95 0.179 ms
  fullfsync   median 7.827 ms   p95 8.279 ms      64x slower
```

About five record writes per dispatch, so **~40 ms added per dispatch** — 0.1%
of a thirty-second job. **Owner's decision: take the slower one.** The cost is
unnoticeable and it is the difference between "we wrote it down" and "we think
we wrote it down".

Two further guards named for the descriptor work, both in scope:

- device and inode must come from `fstat` on the **exact retained descriptor**,
  not from a path — otherwise the identity is still about a name;
- the spike must cover **descriptor lifetime and file-action ordering**, not
  only `POSIX_SPAWN_CLOEXEC_DEFAULT`.

## What is actually new

0. **`F_FULLFSYNC` replaces `fsync`**, and `.installedButNotFlushed` stops
   authorising a launch. This lands FIRST and on its own — it changes shipped
   behaviour and is not part of the descriptor work.
1. **Deliver by descriptor, not by path.** Resolution opens the directory
   `O_DIRECTORY` and holds the descriptor; the spawn uses
   `posix_spawn_file_actions_addfchdir_np` instead of `addchdir_np`.
2. **Split path-at-open from identity evidence.** A retained descriptor
   establishes a directory OBJECT. The pathname is a separate, weaker fact and
   is reported as such rather than as "the directory at exec".
3. **Rename to `initial-cwd-at-exec`.** It establishes where the child was when
   `exec` began and nothing after.
4. **`null` stops meaning "unconfined".** It means cowork applied no
   directory-changing action.
5. **No `access` field.** Deleted, not reserved.

Today the resolved device+inode are recorded and **never read again** — the
child is started by path. This is the third instance in this codebase of a value
captured, persisted, and read by nobody; the other two were live bugs found and
fixed on 2026-08-04.

## Spike — DONE, 2026-08-04. All three questions answered, code discarded.

Run against the real spawn flags cowork uses (`CLOEXEC_DEFAULT | SETPGROUP |
SETSIGMASK | SETSIGDEF`), with the stdio `adddup2` actions present, child
`/bin/pwd`:

```
  target  = /tmp/spike-pnVq9D/real
  Q1 fd held, O_CLOEXEC : child cwd = /private/tmp/spike-pnVq9D/real
  Q2 after path swap    : child cwd = /private/tmp/spike-pnVq9D/moved
  Q3 fd closed early    : spawn FAILED errno 9 (Bad file descriptor)
```

**Q1 — it works.** The action survives `CLOEXEC_DEFAULT` and coexists with the
`adddup2` actions. `O_CLOEXEC` on the directory descriptor is fine: the chdir
happens before `exec`, so close-on-exec does not interfere.

**Q2 — the swap becomes unreachable, which is the whole point.** The directory
was renamed away and a decoy put at its path between `open` and `posix_spawn`.
The child landed in the ORIGINAL directory — now at `/moved` — not the decoy
now answering to the old name. Delivering by descriptor does not detect the
swap; it makes it irrelevant.

**Q3 — the parent MUST hold the descriptor open until `posix_spawn` returns.**
Closing it first fails the spawn with `EBADF`. So the descriptor's lifetime is
owned by whoever performs the spawn, and resolution cannot hand over a path and
drop the handle. This is a real constraint on where the descriptor lives and it
was not obvious.

**Also found: `posix_spawn_file_actions_addfchdir_np` is DEPRECATED as of macOS
26.0**, replaced by `posix_spawn_file_actions_addfchdir` (no `_np`). Use the
current name; the plan named the deprecated one throughout.

## Sequence

0. Land the flush fix and the authorisation change, with their own tests.
   Then spike.
1. Tests, written by the owner, driving a REAL worker: the child starts in the
   granted directory; a directory replaced between resolution and spawn does not
   redirect it; `null` produces no directory action and says so; the record
   distinguishes path-at-open from device+inode.
2. Confirm red, with failure text naming the defect.
3. Implement.
4. Xcode MCP full suite. Baseline **492 / 477 / 15** — the 15 are deliberate
   `unimplemented()` placeholders and must not move.
5. Prove through `.build/release/cowork` over stdio.

## What this milestone does NOT do

- It does not confine a CLI worker, and carries no field discussing confinement.
- It does not establish where the worker is after `exec`. The executable may
  `chdir` and cowork has no reach past that.
- It does not touch the `workspaces` argv surface at all.
- Persisted canonical paths remain a disclosure surface. Named, not solved.
