# ADR 010: Bound a worker by silence, not by duration

## Status

Accepted (implemented) - 2026-07-26

> A worker has three bounds, each answering a different question. `idle_seconds`
> measures **silence** — time since the worker last said anything — and is the early
> answer to "has it stopped?". `timeout_seconds` measures **total wall time** and is a
> runaway ceiling, not a work budget. `cpu_seconds` is the kernel's, applied in the
> child. A live session bounds one turn, not the conversation.
>
> Each ending names itself: `cli.idle-timeout` / `idle=Ns` for silence,
> `cli.deadline` / `timeout=Ns` for the ceiling. A worker that finished on its own
> outranks either clock.
>
> This record also **corrects [ADR 003](003-bound-workers-to-their-orchestrator-without-a-daemon.md)
> rule 7**, which claimed `RLIMIT_CPU` was "the one guarantee that survives every
> escape". On Darwin it is not.

Depends on: [ADR 000](000-define-cowork-purpose-as-truthful-dispatch.md),
[ADR 003](003-bound-workers-to-their-orchestrator-without-a-daemon.md),
[ADR 006](006-model-workers-by-transport-not-by-location.md).

Amends [ADR 003](003-bound-workers-to-their-orchestrator-without-a-daemon.md) rule 7.

## Context

A worker got a total-runtime budget: 1800 seconds to finish everything, killed on the
clock however well it was doing.

Measured: a 500-step plan was killed at exactly 1800s having completed 83 steps
correctly — each one ticked, committed, and in order, with zero repeated work. Cowork
reported `timed_out`. That is a hang report for a worker that never hung, and it kills
precisely the work cowork exists to dispatch.

The deadline was answering the wrong question. What deserves killing is a worker that
has **stopped** — hung on a permission prompt nobody will answer, wedged on a socket,
gone quiet. "It has been working for a long time" and "it stopped working" are
different facts, and one number was being used for both.

Two things had to be true before silence could be measured at all, and neither was:

* **Cowork could not hear a live worker.** The drain used a read that blocks until it
  has a full buffer or EOF, so a worker emitting a line every 200ms delivered *nothing*
  until it died, then everything at once. There was no liveness signal to run a clock
  against.
* **`SIGXCPU` is catchable on Darwin.** Measured: a child ignoring it burned 5
  CPU-seconds under a hard limit of 2 and kept running. ADR 003 rule 7 called this
  bound the guarantee that survives every escape, and used that claim to justify
  treating wall-clock limits as a convenience. The claim is false on this platform.

## Decision

Three clocks, three questions, three names.

```text
  idle_seconds      silence since the worker last spoke     early: has it stopped?
  timeout_seconds   total wall time since the spawn         a runaway ceiling
  cpu_seconds       kernel CPU, applied in the child        an ordinary runaway
```

1. **The deadline measures silence.** Any output resets it. A worker still producing
   output is still working, however long it has been going.

2. **The ceiling is not a work budget.** `timeout_seconds` keeps its exact meaning, so
   a row that already set it gets what it always got; only the default moves (1800 →
   86400). It exists so that "not silent" cannot mean "immortal" — a worker chattering
   while achieving nothing is bounded by this and nothing else.

3. **Silence is only measured where silence means something.** A stream-json worker
   emits an event per step, so a gap is evidence. A `raw` or single-JSON worker
   contracts to say exactly one thing, at the end — it is silent for its whole run *by
   design*, and a fuse there would kill healthy work sooner than the ceiling it
   replaced. Those wires get no silence budget unless the user asks for one.

4. **A default never refuses a user's config.** An explicit `idle_seconds` at or above
   an explicit `timeout_seconds` is incoherent and refused by name. But when cowork's
   own default collides with a number the user wrote, the *default* stands down. A
   failure the user did not cause and cannot read is not a diagnosis. (Learned twice:
   the same mistake reappeared in the session ceiling's default, capping a
   `timeout_seconds` a user had deliberately raised.)

5. **A session bounds one turn, not the conversation.** A session that has taken
   twenty turns has not used anything up. `[cli.<name>.session] timeout_seconds`
   bounds a turn and the opening handshake, defaulting to what a row got before the
   ceiling was raised.

6. **Each ending names itself.** `cli.idle-timeout` / `idle=Ns` and `cli.deadline` /
   `timeout=Ns` are different diagnoses — "it stopped talking after 45 minutes of
   work" and "it never stopped" call for opposite responses, and a caller cannot pick
   one if both arrive as the same fact.

7. **A reaped worker outranks every clock.** If it ended itself, it ended itself,
   whatever the stopwatch said a moment later.

8. **No clock observes progress, and no diagnostic pretends otherwise.** Cowork sees
   bytes, not work. No diagnostic contains the words *hung*, *stuck*, *wedged*, or
   *progress*; every string says `idle=`, `timeout=`, or `cpu=`.

### Amendment to ADR 003 rule 7

Rule 7 said the kernel CPU limit is "the one guarantee that survives every escape" and
that a worker which orphans itself "still cannot burn the machine: the kernel
`SIGXCPU`s it."

**That is false on Darwin.** `SIGXCPU` is delivered once and is catchable, so a worker
that installs `SIG_IGN` outlives its CPU budget.

The honest statement is narrower: the CPU limit stops an *ordinary* runaway, and the
**wall-clock deadline** is what bounds a worker that declines to die. A worker that
leaves its process group, orphans itself, and ignores `SIGXCPU` is bounded by nothing
cowork currently holds. That is an open gap, recorded rather than papered over.

The limit is also now applied **in the child** rather than by cowork to itself before
the spawn. The old approach made it process-global state on a multi-dispatch server,
so overlapping spawns raced; and because `rlim_max` cannot be raised again by an
unprivileged process, restoring it afterwards silently capped every later dispatch
that asked for more. Both measured.

## Consequences

**Long work is no longer killed for being long.** The case that motivated this now
runs to completion.

**A hung worker is caught faster than before**, where cowork can hear the wire: 900
seconds of silence rather than 1800 seconds of wall clock.

**On wires cowork cannot parse there is no liveness oracle at all.** Those rows are
bounded only by the ceiling, now 24 hours by default. A worker that thinks silently
for 35 minutes is no longer killed — but neither is one that wedged at minute two.
That is the honest trade for a wire whose contract is one answer at the end.

**A worker that talks without working is bounded only by the ceiling.** Deliberate.
Detecting it would require a progress oracle, and cowork does not have one.

**The endpoint transport is excluded, and its real bound is a turn cap.** An
endpoint has no silence clock and no dispatch-level wall clock. It hardcodes a
180-second **per-request** timeout and a tool loop of at most **eight turns**,
neither configurable — so the worst case is roughly 24 minutes, and the bound a
user actually hits is the turn cap: a task needing a ninth tool call fails with
`endpoint.turn-limit` and no recourse. Observing silence needs a streaming
client, which is why fixing this properly is not a config key. Stated here rather
than left for someone to discover by hitting it.

**Applying the CPU limit in the child means spawning through a shell.** Values are
positional parameters, never interpolated, so nothing in a task or a row's argv can
inject shell — but `posix_spawn` now always succeeds, so a missing executable fails
later and differently than it used to. This amends
[ADR 007](007-open-the-cli-transport-to-any-agent-by-descriptor.md) clause 5,
whose guarantee survives — values travel as positional parameters — while its
"no shell is involved" phrasing does not.
