# ADR 003: Bound every worker to its orchestrator, without a daemon

## Status

Accepted - 2026-07-16

Depends on: [ADR 001](001-fix-the-tool-list-as-cowork-public-contract.md).

## Context

Cowork's contract ([ADR 001](001-fix-the-tool-list-as-cowork-public-contract.md))
requires this of the machinery beneath it:

- **no worker outlives the orchestrator that fired it** — a running agent with
  nobody left to collect its result is a liability, not a feature: it burns
  budget, it can still mutate a workspace, and its output will never be read;
- **every host can observe dispatches** — four host CLIs run as separate
  processes on one Mac, and a monitor may watch from outside the session that
  fired the work;
- lifecycle events form **one stream any plugin or agent can watch**;
- dispatches are **attributed** to their orchestrator, including when a worker
  dispatches its own workers.

The obvious reading of "shared, observable, durable" is a background service: a
daemon owning state, a protocol for clients, supervision to keep it alive, an
installer to place it, and a schema to migrate as it evolves. That reading is
wrong and expensive — it makes the runtime a distributed system before a single
agent runs. The operating system already provides sharing and durability.

The harder half is the first requirement. macOS offers no `PR_SET_PDEATHSIG`: a
child is **not** killed when its parent dies, and an orphan is re-parented to
`launchd` and keeps running. Death has to be arranged deliberately; it is not the
default, and assuming otherwise is how zombie agents happen.

## Decision

**Cowork has no daemon. A worker's life is bounded by its orchestrator's, for
every worker cowork's three mechanisms can find (rule 3).**
State lives on the filesystem.

> **Implementation status (current Swift build).** The rules below are the full
> design; this note says which parts ship today. **Shipped:** the write-ahead
> record (rule 0), a supervisor per dispatch (rule 1), the death pipe + explicit
> shutdown + reconciliation (rule 2), `SIGTERM`→`SIGKILL` grace (rule 4), every
> dispatch reaching a terminal event (rule 5), `RLIMIT_CPU` (rule 7, CPU only),
> and the filesystem store, append-only event stream, atomic-rename durability,
> and environment attribution (rules 8–11), best-effort isolation that reports its
> own failure (rule 12), **and the descendant sweep plus the containment-fault
> report (rule 3, all three steps)**. In the ordinary case a
> worker cowork spawns cannot outlive its orchestrator — the death pipe and the
> process-group kill see to that — and an *ordinary* CPU-bound escapee is killed
> by the kernel (but see rule 7: `SIGXCPU` is catchable on Darwin, so a worker
> that ignores it is bounded by the wall-clock deadline, not by the kernel).
>
> **Rule 3 shipped on 2026-07-26, and it shipped because it was measured
> failing.** Seven agent helper processes, re-parented to `launchd`, the oldest
> alive 10.5 hours, had accumulated silently across a day of ordinary dispatches.
> Nothing told the user; they were found by accident. Reconciliation used to mark
> an abandoned dispatch cancelled and explicitly leave a surviving worker alone,
> so an escapee was neither prevented, nor killed later, nor reported. It now
> sweeps processes as well as records, and it does so keyed on the containment
> artifact's own existence rather than on the record's state — because **every
> path that leaks writes a terminal record before it leaks**, so a sweep that
> consulted the state would have been skipped for exactly the measured case.
>
> What cowork now guarantees, stated as narrowly as it is true. A process cowork
> spawned is **reached** when any one of three things is true of it:
>
> 1. it still carries the dispatch's exec-time environment mark;
> 2. it was recorded in the dispatch's ledger while cowork was watching;
> 3. it is still in a process group cowork's own worker created.
>
> Everything reached is signalled, re-checked by (pid, start), and either verified
> dead or **named** — on the supervisor's completion, on orchestrator death, on
> cancel, and, when both the orchestrator and the supervisor are gone, by any
> later cowork invocation, retried until clean. Anything still alive after that,
> and any dispatch whose containment was never verified at all, is reported as a
> containment fault or as `unchecked` — on the record, in `status`, in `list`, in
> the event stream, and in a machine-wide `~/.cowork/containment.ndjson` — never
> as a clean termination. `list` marks a row only when the verdict is a fault or
> when the containment artifact is still on disk to be checked: a record written
> before containment shipped decodes as `unchecked` and truthfully is, but marking
> every one would light up a user's whole history over work that ended long ago,
> which trains the eye to ignore the mark that matters.
>
> **What that does not say, deliberately.** It is not "never leaks". A process is
> out of reach when it is invisible to *all three*: its environment cannot be read
> (a platform binary, or a deliberately scrubbed `exec`), it left the worker's
> process group, and no walk saw it while it was still a descendant. The concrete
> shape is a helper daemonised the textbook way — `fork` → `setsid` → `fork` →
> `exec` — where the middle process exits within microseconds, so the grandchild
> is never anyone's descendant at any instant a walk could run. Cowork cannot find
> that one, and it does not claim to: the honest reading of a `clean` verdict is
> "cowork looked with the three mechanisms it has and found nothing", which is a
> narrower sentence than "nothing cowork started is alive". No unprivileged
> mechanism on macOS can make the wider one true (see the closing table).
>
> **Ordering, stated honestly.** A `containment_fault` event precedes the terminal
> event on the supervisor's own two exits. It does *not* on `cancel` when the
> supervisor already published, nor on the cold sweep, which by nature reports on
> dispatches whose terminal event went out hours earlier. A monitor keyed on
> terminal events must therefore not treat one as the last word on containment;
> the record, `status`, `list` and the machine-wide log are the authoritative
> surfaces.
>
> **Still designed but not shipped:** the `O_EXCL` concurrency slots (rule 6 — no
> machine-wide concurrency cap is enforced yet), and the address-space / file-size
> / descriptor rlimits (rule 7 sets `RLIMIT_CPU` only).
>
> **Workspace is a grant, not a sandbox.** A dispatch's `workspace` `chdir`s the
> worker into a directory; it is **not** filesystem confinement — a worker is not
> stopped from reading or writing elsewhere. The Seatbelt experiments in the
> Evidence below explore a *future*, stronger confinement (allow-list writes,
> deny-list reads) that is **not** part of the current build. CLI workers' own
> sandboxes are not trusted: Codex runs with its sandbox off
> (`danger-full-access`), so cowork's hold on a worker is the process group, the
> death pipe, and `RLIMIT_CPU`. The honest current guarantee is "a worker cowork
> can find cannot outlive its orchestrator, and cannot run unbounded in
> wall-clock time" — not
> "a worker cannot burn unbounded CPU" (rule 7: `SIGXCPU` is catchable), and not
> "a worker cannot touch your filesystem."

0. **A dispatch is recorded before it exists.** The record is written and
   published *before* the process is spawned, never after. Spawn-then-record has
   a window in which a crash leaves a running worker nothing knows about — an
   untracked process is a leak with no name, and no later reconciliation can
   recover what was never written down. Write-ahead makes the record, not the
   process, the source of truth: every worker cowork has ever started is
   knowable, in flight or terminal, without exception.
1. **Every dispatch is a supervisor process.** Cowork spawns a small supervisor
   which owns the real work (a CLI child, or an endpoint loop in-process). The
   supervisor holds the death pipe, owns the process group, enforces the timeout,
   runs teardown, and posts events. It exists for exactly the dispatch's lifetime.
2. **No orphan that cowork can find, and it looks three ways.** A worker must not
   survive its orchestrator. This is a safety property, not a convenience, and it
   is enforced by three mechanisms that cover each other's gaps. The claim is
   deliberately not "no orphans, ever": a helper daemonised the textbook way is
   invisible to all three (see *What that does not say* above), so `clean` means
   the three mechanisms looked and found nothing — narrower than "nothing cowork
   started is alive", and the only one of the two that is true. The mechanisms:
   - **A death pipe.** Each supervisor inherits an open pipe from the
     orchestrator. If the orchestrator dies — including by `SIGKILL` — the
     kernel closes its descriptors, the supervisor reads EOF immediately, and
     terminates. This is kernel-enforced and needs no polling and no cooperation
     from the dying process.
   - **Explicit shutdown.** On clean exit the orchestrator terminates its
     supervisors' process groups directly, rather than waiting for them to
     notice.
   - **Reconciliation.** Any ordinary cowork invocation reconciles dispatches
     recorded as live whose process is gone: it kills survivors and posts their
     terminal event. This catches the residual case where both orchestrator and
     supervisor die at once. *Ordinary* excludes the read-only modes — `watch`
     and `timeline` — which deliberately do not reconcile, so a reader is safe to
     run against someone else's live work. Reconciliation also does not run
     teardown: a reconciled dispatch ends `cancelled`, ADR 002 rule 10 keeps a
     cancelled dispatch's workspace, and tearing down here would destroy the
     evidence of the failure being reconciled.
3. **Each worker owns a process group, and the group is not enough.** Killing the
   group cannot take the orchestrator with it, and it reliably takes ordinary
   descendants. But a CLI agent may put its helpers in their own process group,
   and Claude Code does (see Evidence). Containment is therefore three steps —
   **and the order below is a correction, because the order this rule originally
   gave silently disabled its own step 2**:
   - **find, then kill, everything the dispatch spawned.** Three mechanisms,
     chosen because they fail on *disjoint* populations, so their union is
     strictly stronger than any one:
     - the **exec-time environment mark** every worker is stamped with. The
       kernel records it at `exec`, so it survives `setsid`, re-parenting to
       `launchd`, and every descriptor being closed — which is exactly what an
       escaped helper has done to every other handle. It has no timing race at
       all: anything alive when the scan runs is discoverable however it was
       born. Its limit is that macOS redacts the environment block for platform
       binaries (see Evidence — the correction).
     - the **recorded ledger** of what cowork spawned, written the instant
       `posix_spawn` returns and appended to as descendants are observed. It
       reads processes the mark cannot, and it owns the race the mark does not:
       a helper born and orphaned between two looks was never written down. Both
       spawn paths walk while the dispatch runs — the one-shot on its reap poll,
       the live session at every turn boundary and while it reads or parks —
       because a helper is a *descendant* only while the worker is alive.
     - **membership of a process group cowork's own worker created**, read out of
       the live process table on every pass. This is the mechanism that reaches an
       ordinary background child, and it needs neither a readable environment nor
       a walk that happened to be in time. It survives the worker: a group with
       members has never been freed, so its id cannot have been handed to a
       stranger — measured on this kernel, where 400,000 consecutive pid
       allocations (the space wraps at ~100,000) never reallocated a pid that was
       live as a pgid. Members are signalled **per pid**, not with `killpg`, which
       bounds the blast radius and lets a survivor be named. The one `killpg` hop
       that remains is used only while the recorded leader is verifiably itself.

       This mechanism was nearly lost. Making the group kill conditional on the
       leader being alive switched it off entirely — containment runs *after* the
       worker has ended — and a `something &` child then fell through all three
       mechanisms while its dispatch recorded `containment=clean`. A missed kill
       is a leak; an affirmative claim of clean termination beside a live process
       cowork started is the lie ADR 000 exists to forbid.
   - **then the caller kills its own process group, last.** This is the
     correction. The rule used to say kill the group *first*, but the supervisor
     is IN the group it kills — `SuperviseMode` ends with
     `kill(-getpid(), SIGKILL)` — so on the orchestrator-death path, the one that
     matters most, the process that was supposed to perform step 2 had already
     killed itself. Sweep first; die last; publish before either.

     Sweeping first has a cost the original order hid, and it must be paid
     explicitly: **killing the worker is what wakes the supervisor's other
     thread.** A supervisor has two publishers by construction, and while the
     death handler sweeps, the main thread reaps the worker cowork itself just
     `SIGTERM`ed and is ready to publish that worker's mangled exit as the
     backend's own ending — or, if the worker had already flushed an answer,
     `succeeded`, which runs teardown and deletes the workspace of a dispatch that
     was in truth cancelled. So the death handler **claims the ending before it
     kills anything**. A worker that genuinely finished first still wins the claim
     first and keeps its real ending; only an ending cowork's own kill produced is
     withheld from the thread that observed it.
   - **verify, and if anything cowork spawned is observably still alive, report a
     containment fault**. Cowork never claims a clean termination it did not
     achieve. An escape is a fact to publish, not a detail to swallow. A dispatch
     whose containment was never verified reads **`unchecked`**, not `clean`:
     "we did not look" and "we looked and found nothing" are different facts and
     only the second is a guarantee. A fault never changes the dispatch's
     terminal state — what the worker did and whether cowork cleaned up after it
     are separate facts — and it states observations only, never a diagnosis
     ("this process cowork started is still running after cowork tried to kill
     it", never "hung" or "runaway").
4. **A killed worker gets to clean up and say so.** Termination is
   `SIGTERM`, then a grace period, then `SIGKILL` of the process group. Within
   the grace period the supervisor posts its terminal event and runs teardown.
5. **Every dispatch reaches a terminal event. No exceptions.** If a supervisor
   dies without reporting, its orchestrator reports on its behalf. If both die,
   reconciliation reports it on the next invocation. A dispatch never silently
   disappears from the stream — silence is the one outcome cowork must never
   produce, because a caller cannot distinguish it from work still in progress.
6. **Concurrency is bounded per backend, without a daemon.** A dispatch acquires
   a slot by creating a slot file with `O_EXCL`; slots whose owning process is
   gone are reclaimed by liveness check. That gives machine-wide limits — which
   matter most for locally hosted models, where the constraint is one GPU — with
   no arbiter process.
7. **The kernel enforces resource bounds, not cowork.** A limit set here is
   inherited across `fork`, `exec` **and `setsid`**, cannot be raised by the
   process it binds, and is enforced with no bookkeeping whatsoever — which is why
   the kernel is the right place for it rather than a watcher cowork would have to
   run.

   **What is actually enforced today is CPU seconds, and nothing else.** Address
   space, file size and descriptor limits belong here by the same reasoning and are
   not built, so a runaway worker can exhaust memory, fill a disk, or drain the
   descriptor table and cowork will not stop it. The mechanism extends to all three
   with no new machinery — the CPU limit is applied by `ulimit -t` in the child,
   because `posix_spawn` cannot set an rlimit, and `-v`, `-f` and `-n` ride the same
   path. What is missing is a defensible NUMBER for each: a cap below what a real
   agent needs kills healthy work and reads as the agent crashing rather than as
   cowork killing it, which is a worse failure than no cap at all. Recorded in
   [docs/future-work.md](../../future-work.md) with what would settle it.

   The limit is applied **in the child** — a one-line shell that sets it and
   `exec`s the worker — never by cowork to itself before the spawn. Doing the
   latter made the bound process-global on a multi-dispatch server, so
   overlapping spawns raced over each other's budget; and because `rlim_max`
   cannot be raised again by an unprivileged process, restoring it afterwards
   silently capped every later dispatch that asked for more.

   **This is not the guarantee it was once claimed to be, and the correction is
   load-bearing** — see
   [ADR 010](010-bound-a-worker-by-silence-not-by-duration.md), which amends this
   rule. An earlier version of this rule called `RLIMIT_CPU` "the one
   guarantee that survives every escape". On Darwin it is not: `SIGXCPU` is
   delivered **once** and is **catchable**, so a worker that installs
   `SIG_IGN` outlives its CPU budget. Measured on macOS 26 — a child ignoring
   `SIGXCPU` burned 5 CPU-seconds under a hard limit of 2 and kept running.

   So the honest statement is narrower: the CPU limit stops an *ordinary*
   runaway, and cowork's **wall-clock deadline** is what bounds a worker that
   declines to die. A worker that leaves its process group, orphans itself, and
   ignores `SIGXCPU` is bounded by nothing cowork currently holds — that is a
   real, open gap, recorded here rather than papered over. Where the OS will do
   the work cowork still delegates; it just no longer claims the OS does more
   than it does.
8. **The filesystem is the shared store.** Every host reads the same directory,
   so all four can observe the same dispatches with no protocol, no server, and
   no client library.
9. **The event stream is an append-only file.** Concurrent writers are safe
   without coordination: `O_APPEND` plus POSIX 2.9.7, which requires a `write()`
   on a regular file to be atomic against other reads and writes of it, with **no
   size bound**. Not `PIPE_BUF` — that governs pipes and FIFOs and says nothing
   about a regular file ([ADR 001](001-fix-the-tool-list-as-cowork-public-contract.md)).
   Event lines stay small anyway, by a separate and deliberately conservative
   4096-byte cap that keeps one event readable as one line, which is why bulk
   worker output goes to a per-dispatch log rather than into the stream.
10. **State updates are atomic by rename.** Write a temporary file, `rename(2)`
   over the target. That is the whole durability mechanism.
11. **Attribution rides the environment.** The current dispatch's identity is
   injected into each worker's environment, so a worker calling cowork is
   attributed with no coordination.
12. **Isolation is best-effort, and says so.** A row that asks for an isolation
   directory gets one when cowork can make one. When it cannot — a full disk, a
   read-only parent — the dispatch **runs anyway, unisolated**, rather than being
   refused. That is a deliberate trade and it belongs in the record rather than in
   the shape of a function: cowork's promise is to report truthfully what
   happened, refusing real work over a hygiene measure serves nobody, and
   pretending the isolation held would be a lie. The failure is reported as a
   diagnostic on the dispatch, so a caller who needs isolation can see it did not
   happen. `SIGKILL` can also leave the directory behind until a later cowork
   invocation reconciles it; ordinary exits remove it.

   *Appended rather than inserted.* A rule added in the middle renumbers every
   rule after it, and the citations do not move with it — six references inside
   this record, and ADR 010's own declared "Amends ADR 003 rule 7", all silently
   came to mean a different decision. New rules go on the end.

## Consequences

**Positive**

- An entire class of machinery never exists: no service, no protocol, no
  versioned wire format, no client SDK, no supervision, no installer for a
  background component, no schema migrations.
- Nothing that cowork can find is left running. Closing a host CLI does not leave
  an agent editing a workspace unattended — which is the failure mode that most
  deserves preventing — for every worker the three mechanisms of rule 3 can see.
  A helper daemonised the textbook way is not one of them, and rule 2 says so.
- Consumers are universal. `tail -f` on the event stream is a first-class client,
  on equal terms with any panel or monitor agent.
- No single point of failure: one broken dispatch cannot take down another,
  because no process is shared.

**Negative and accepted costs**

- **No fire-and-forget across sessions.** A long dispatch dies with the session
  that fired it. Work in progress is lost, and there is no "start it now, collect
  it tomorrow". This is the direct price of the no-orphans rule and it is paid
  knowingly — see *Explicitly dropped: fire-and-forget across sessions* below,
  which records it as a firm decision rather than an open gap.
- **A supervisor process per dispatch.** The death pipe, the process group, the
  timeout, teardown, and event reporting all need something alive that cowork
  controls. That is one extra process per dispatch — the price of never leaking a
  worker, and the reason `SIGKILL` of the orchestrator is survivable.
- **The residual death gap is small but real.** The death pipe is immediate and
  kernel-enforced, so an orchestrator dying by any means kills its workers. The
  remaining hole is both the orchestrator *and* a supervisor being `SIGKILL`ed in
  the same instant: that worker survives until reconciliation notices, which
  requires someone to invoke cowork. Bounded by the next invocation, not by a
  clock.
- **Reconciliation makes the stream eventually truthful, not instantly.** A
  dispatch whose supervisor was `SIGKILL`ed is reported terminal when the next
  invocation reconciles it, so its terminal event can lag reality. It always
  arrives; it is not always prompt.
- **Slot files can leak.** A process that dies without releasing its slot leaves
  it held until a liveness check reclaims it. Concurrency limits are therefore
  self-healing rather than exact, and a pid can in principle be reused before
  reclamation.
- **Containment is best-effort against a hostile or careless CLI.** A vendor CLI
  that puts helpers in their own process group defeats `killpg`, and one whose
  helper has already orphaned cannot be found by walking a tree. Cowork tracks
  what it spawned and sweeps, but a determined escape wins. macOS offers no
  cgroup-equivalent to make this airtight. The honest limit is: cowork detects
  and reports an escape; it cannot always prevent one.

  Narrowed by the mark (2026-07-26) and by group reach (2026-07-27), and worth
  stating precisely because "best effort" was doing a lot of unexamined work in
  this bullet. A *careless* escape — `setsid`, orphaned, all descriptors closed,
  which is what real vendor CLIs actually do — is found and killed, because none
  of that removes the exec-time mark. A helper that never leaves the group is
  found and killed whether or not its environment can be read, because the group
  is followed live rather than remembered.

  What remains out of reach needs **all three** mechanisms to be blind at once:
  an unreadable environment (a platform binary, or a deliberately scrubbed
  `exec`), a departure from the worker's process group, and a birth-and-orphaning
  that no walk was in time for. The textbook daemonisation — `fork` → `setsid` →
  `fork` → `exec`, middle process exiting at once — is exactly that, and no walk
  cadence can fix it: the grandchild is never a descendant at any instant a walk
  could run. Cowork reports rather than pretends, and a `clean` verdict means "the
  three mechanisms looked and found nothing", never "nothing is alive".

- **A scan runs on every death path, and it costs a whole-process-table read.**
  Measured at 2.2 ms across 651 processes, unprivileged, and it runs a handful of
  times per dispatch — so it is charged at the end of a dispatch rather than
  continuously. That is the price of having no daemon: nothing is watching, so
  something has to look.
- **The machine-wide watch rides tool calls, and that is a deliberate reversal.** It
  used to run exactly once, at MCP server start-up, which reads as the no-daemon
  thesis but was in fact the reason nothing was told: a host CLI holds one stdio
  server open for a whole session, and the measured orphans accumulated *across
  that session*. A start-up-only sweep would have found nothing in the morning and
  never looked again. It now runs at most once a minute, on a background thread,
  triggered by tool calls that are happening anyway — so no tool call waits on it,
  and the MCP `initialize` reply is never behind a sweep that may spend seconds on
  a stubborn survivor. This is still not a daemon: nothing is scheduled, nothing
  is installed, and a machine with no cowork running has nothing watching it.
- **State can be observed mid-flight.** A reader may see a dispatch between
  atomic writes and must tolerate a moment-stale state. There are no transactions
  across files.
- **The 4096-byte line cap is a real constraint, not a detail.** It binds every
  future addition to the event schema. It is a readability choice rather than an
  atomicity one — the atomicity has no size bound — so an over-long line is not
  torn by the kernel; it is dropped by cowork, deliberately, because a line no
  reader can consume as one event is worse than a missing one.
- **The stream grows without bound** and needs rotation — a small amount of work
  a daemon would otherwise have owned.

## Explicitly dropped: fire-and-forget across sessions

This is a decision, not a gap on a backlog. **Cowork does not support starting a
dispatch, closing the session, and collecting the result later.** A dispatch
lives and dies with the orchestrator that fired it, and this will not be added
under this ADR.

The reason is that fire-and-forget is the *negation* of the invariant this whole
design is built on. "Start it now, collect it tomorrow" requires a worker to
outlive its orchestrator — which is exactly the orphan the no-orphans rule
(Decision points 1–7, and the death pipe proven in Evidence) exists to prevent.
The two cannot both hold. Every property this ADR buys — no daemon, no protocol,
no background component, no schema to migrate, and above all *nothing left
editing a workspace after its session closes* — is paid for with precisely this
capability. Adding it back does not extend cowork; it replaces its foundation.

Delivering fire-and-forget would mean one of:

- a **persistent daemon** that adopts and reconciles orphaned dispatches — the
  distributed system this ADR was written to avoid, with its own supervision,
  wire format, installer, and migrations;
- **re-parenting workers to `launchd`** so they survive session death — which
  makes the orphan that Evidence caught alive-after-a-day the *intended* state
  rather than the failure mode;
- a **VM or EndpointSecurity boundary** owning worker lifecycle out of process.

Each is a different product with a different threat model and a different
operational surface. If cross-session durability is ever genuinely required, it
is a **new ADR that supersedes this one**, made deliberately and with that cost
named — not a feature slipped in beside the current model. Until such an ADR
exists, treat any request for background, detached, or resumable-after-exit
dispatch as out of scope by design, and report it as such rather than
implementing a partial version that quietly breaks the no-orphans guarantee.

## Validation and evidence

Validated on 2026-07-16 against a real host, before any implementation.

**Proven.**

- *Process-group kill contains an ordinary tree.* A leader in its own group with
  three descendants: 4 members before `kill -TERM -pgid`, 0 after, no strays.
- *The death pipe fires on `SIGKILL` of the orchestrator.* A child holding only
  the read end of an inherited pipe had `sysread` return 0 — EOF — the moment the
  parent was `SIGKILL`ed, and exited. No polling, no cleanup handler in the dying
  process, no detection window. This is the mechanism the no-orphans rule rests
  on and it behaves as claimed.
- *Signalling a process group you do not own kills you instead.* Demonstrated
  accidentally, by signalling a mis-derived pgid and killing the tooling that
  sent it. Hence the ordering above, and hence each worker owning its own group.

**Disproven — a real CLI escapes the process group.**

Claude Code runs its background PTY host in **its own process group**, not its
parent's:

```text
  PID   PGID  PPID  ETIME        COMM
  1234  1234  9999              claude               <- worker, group 1234
  1235  1235   1234              claude bg-pty-host   <- child of 1234, group 1235
 5678  5678     1  1d claude bg-pty-host   <- orphan, PPID 1, alive 1 day
```

A `killpg` of the worker's group therefore does **not** reach its helpers, and an
orphaned helper was found alive having survived over a day —
re-parented to `launchd`, exactly the failure this ADR exists to prevent. The
escape is not hypothetical and it is not ours to fix in the vendor's CLI.

This is why containment is three steps rather than one, and why an unkillable
escape is reported rather than assumed away. It also means this ADR's
confirmation is a genuine test that would fail today against a naive
implementation — which is the point of writing it down.

**Total containment is not available to an unprivileged process on macOS.**

Every kernel mechanism that would deliver it was tested and rejected by the OS:

```text
  kqueue EVFILT_PROC   NOTE_EXIT   OK
                       NOTE_FORK   OK      (says a fork happened...)
                       NOTE_EXEC   OK
                       NOTE_TRACK  ENOTSUP (...but never says what it made)
  audit sessions       setaudit_addr(AU_ASSIGN_ASID)  EPERM
  cgroups              do not exist on macOS
```

`NOTE_TRACK` is the only mechanism that reports a forked child's pid to a
watcher, and the kernel refuses it. Audit sessions would give an inherited,
unforgeable group identity, and creating one requires privilege. So a watcher
cannot be *told* about descendants; it can only *look* for them, and looking
races with a process that forks, escapes its group, and is orphaned between two
looks.

**Correction, 2026-07-26: a worker CAN be found by a mark it carries, and this
ADR was wrong to conclude otherwise.**

The original finding read: "`KERN_PROCARGS2` returns a process's argv but macOS
redacts its environment, and `ps -E` shows nothing even for one's own child. A
worker cannot be found by a mark it carries." The measurement was correct. The
generalisation was not — the redaction applies to **platform binaries**, and the
first thing anyone reaches for when probing this (`/bin/sleep`, `/bin/sh`,
`ps -E` on a shell) is one. Re-measured on macOS 26:

```text
  /bin/sleep                    34 bytes    0 env vars   mark invisible
  /bin/sh                       29 bytes    0 env vars   mark invisible
  /usr/bin/perl                 46 bytes    0 env vars   mark invisible
  /usr/bin/python3            5596 bytes   45 env vars   mark VISIBLE
  node (homebrew)             4708 bytes   39 env vars   mark VISIBLE
  cowork's own release binary             39 env vars    mark VISIBLE
```

Every real CLI agent worker is a non-platform binary. So the mark reaches
precisely the population that escapes, and the escape was reproduced end to end
against it: a Node worker spawned a helper `{detached:true, stdio:'ignore'}` —
`setsid`, every descriptor closed — and exited, orphaning the helper to PPID 1
in its own session and process group. **A cold process that never saw the
dispatch found it by mark alone, in 1.45 ms across 631 processes, unprivileged.**

This is the mechanism `NOTE_TRACK` was refused for. A watcher still cannot be
*told* about a descendant, and still cannot *look* fast enough to beat a fork —
but it does not need to. The kernel stamps the mark at `exec`, so anything alive
when the scan runs is discoverable however it was born, whatever its ppid, pgid
or session became, and whichever descriptors it closed. There is no cadence to
lose a race against.

Its honest gap, reproduced rather than assumed: a helper `exec`d with a
**scrubbed** environment carries no mark and is invisible to this. That is the
recorded ledger's job, and where the ledger never saw it either, it is a fault to
report rather than a leak to swallow.

**What the kernel *will* do, it does perfectly.** Hard `setrlimit` limits were
tested against the same escape:

```text
  setrlimit(RLIMIT_CPU, 2s hard) -> spawn tree -> child setsid()s away

  22264 Cputime limit exceeded: 24   perl ... POSIX::setsid(); exec ...   ESCAPEE KILLED
  22265 Cputime limit exceeded: 24   perl -e '1 while 1'                  child killed
  survivors: 0
```

The limit is inherited across `fork`, `exec` and `setsid`, cannot be raised, and
the kernel enforces it against a process cowork can neither see nor name. This is
why rule 7 delegates resource safety to the OS: a registry cowork keeps can be
crashed, raced, or forgotten; an rlimit cannot.

Its honest boundary: rlimits bound *consumption*, not *existence*, and they are
per-process rather than per-tree. An escapee burning CPU dies. An escapee sitting
idle — like the day-old `bg-pty-host` found here — consumes almost nothing and so
never trips a limit; it is caught by the sweep and the fault report, not by the
kernel.

**Workspace confinement of a real CLI agent works, with an asymmetry worth
naming.** Claude Code was run under `sandbox-exec` against a live task:

```text
  claude under Seatbelt   -> worked: wrote the file, replied DONE
  workspace write         -> landed
  ~/.ssh/id_ed25519 read  -> Operation not permitted
  write outside workspace -> Operation not permitted
```

The profile shape that succeeds is not symmetric, and the asymmetry is the
finding:

```text
  (allow default)                       ;; permissive base
  (deny file-read* <secret paths>)      ;; reads: DENY-LIST  -> best-effort
  (deny file-write*)                    ;; writes: ALLOW-LIST -> strong
  (allow file-write* <workspace> <cli state> <caches>)
```

A deny-default profile with a read allow-list is strictly stronger and **breaks
the agent** — it requires exhaustively knowing every path a vendor CLI reads, and
missing one produces silent failure rather than a diagnostic. The workable
profile therefore allow-lists *writes* and deny-lists *reads*.

Everything from here to the end of this subsection describes that EXPERIMENT, in
the present tense because it is describing a profile that was built and measured.
None of it ships. What ships is stated in the implementation-status note above:
the workspace is a `chdir` grant and nothing stops a worker reading or writing
elsewhere. This paragraph is restated here because a reader arriving at a
security claim mid-document does not necessarily arrive via the note that
qualifies it.

That maps onto the actual threat model rather than an idealised one: **damage is
allow-listed and strongly confined; exfiltration is deny-listed and only
best-effort**, blocking what we thought to name. Under that profile a worker
cannot write outside its workspace. A worker could still read a secret nobody
added to the list. That
is a real limit, stated rather than glossed, and it means the confinement claim
is "cannot damage your machine", not "cannot see your machine".

The honest limit, therefore — and the distinction that matters:

| Target | Cowork's control |
|---|---|
| **Knowing every worker it started, in flight and completed** | **Total** — this is bookkeeping, not kernel cooperation. Rule 0 guarantees it. |
| Its own supervisor and direct children | **Total** — death pipe + owned process group |
| A cooperative CLI's descendants | **Total in practice** — they stay in the group, and the group is followed live rather than remembered, so it holds after the worker itself has gone |
| A vendor CLI's helper that escapes its group *and* orphans | **Found and killed** — the exec-time mark survives `setsid`, re-parenting and closed descriptors (see the 2026-07-26 correction below) |
| A helper with an unreadable environment that stays in the group | **Found and killed** — group membership needs no environment and no walk |
| A helper with an unreadable environment that leaves the group, while the worker lives | **A race, not a guarantee.** It is a descendant, so the walk records it *if a walk lands while it still is one*. The walk runs about once a second; a helper that leaves the group between two walks is never recorded, is never found, and — having no mark to see it by — is not reported either. The dispatch records `clean`, which here means only that the three mechanisms looked and found nothing |
| A helper with an unreadable environment, daemonised (`fork`→`setsid`→`fork`) so it is never a descendant | **Not found, and the verdict says less than a reader may assume.** All three mechanisms are blind at once and no walk cadence closes it. The dispatch still records `clean`, because clean means "cowork's three mechanisms looked and found nothing" — it has never meant "nothing cowork started is alive", and this row is the case where the difference bites |

The first row is the one that must never slip, and it never does: it depends on
cowork writing things down in the right order, not on the kernel agreeing to
help. Cowork cannot forget a worker, cannot lose one, and cannot leave one in an
unknown state — because the record precedes the process and every record reaches
a terminal event (rule 5).

The last row is a property of somebody else's software running on an OS with no
cgroups. Cowork's answer there is not to pretend: it kills everything it can
reach and publishes a containment fault for anything that survives, so a leak is
always visible even when it is not preventable.

Genuine 100% for the last row needs one of: Seatbelt `(deny process-fork)`, which
is total for workers that never spawn (an endpoint loop) and impossible for a CLI
agent whose job is running tools; a virtual machine; or EndpointSecurity with an
entitlement and root. Each is a different product.

Cowork therefore promises what it can keep: it never loses track of what it
spawned, it kills everything it can reach, and it reports — loudly — anything
that survived. A tool that claims total control it does not have is lying, and
lying is the one thing this design forbids.

**Rule 5 was violated, and is now closed.** Performing the journey — not a unit
test — found that killing the server mid-dispatch left a record at `started`
forever. Silence is the one outcome this ADR forbids, because a caller cannot
tell it apart from work still in progress. Reconciliation fixes it, proven by
reproducing the exact failure:

```text
  before:  SIGKILL the server mid-dispatch  ->  queued -> started -> (silence)
  after:   SIGKILL the server mid-dispatch  ->  queued -> started -> cancelled
                                                          reconciled.owner-gone
```

The terminal event was emitted by the *next invocation* — a bare `tools/list`,
not a dispatch — because with no daemon there is no background sweeper and any
invocation reconciles. A live dispatch in the same store was correctly left
alone, so the sweep does not false-positive.

Two details are load-bearing:

- **Owner identity is (pid, start time), never a bare pid.** Pids are recycled, so
  `kill(pid, 0)` can report a live owner that is really an unrelated process, and
  the abandoned dispatch would then be believed alive forever. The kernel's
  recorded start time for that pid cannot be reproduced by a recycled one.
- **Rule 0 is what makes this possible.** Because the record precedes the
  process, an abandoned dispatch is always findable. That is the cost of
  write-ahead being repaid: nothing can be running that was never written down.

The reconciled state is `cancelled`, not `failed`: under the no-orphans rule a
worker does not outlive its orchestrator, so an owner's death *is* a cancellation
by cowork's own design, and blaming the backend for it would be a small lie.

## Confirmation

The decision holds while cowork ships no background service.

It is working when killing an orchestrating session — including with `SIGKILL` —
leaves no process cowork spawned alive, verified by process inspection rather
than by assumption; and when any process that does survive is reported as a
containment fault rather than silently ignored.

**And the inspection has to be able to see a worker.** The acceptance row for
this confirmation was green on the morning seven orphans were found, because it
dispatched a hosted endpoint — whose request loop runs inside the supervisor, so
the configuration under test had no child process at all — and then asked `ps`
for the string `__supervise`, which appears only in cowork's own supervisor argv
and never in a worker's or a helper's. It proved that a supervisor honours EOF on
its death pipe, which is true, and claimed that every supervisor *and worker*
dies with the orchestrator, which it had never tested.

So this confirmation is only met when the check dispatches a **real CLI backend**
and inspects by an identity a helper cannot shed. A row that greps argv for a
cowork string can only ever find cowork's own processes, and the thing that
escapes is somebody else's software.
