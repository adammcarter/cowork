# ADR 001: Only a task cancel stops a worker, and a session's label is a filing label

## Status

Proposed - 2026-12-18

## Context

With waiting tools running as MCP tasks ([ADR 000](000-serve-mcp-through-the-official-sdk.md)),
two questions had to be settled before a worker's life could be trusted to a
task.

**What stops a worker.** Five different things end a task's watch, and in the
SDK three of them write the same "cancelled" record. Measured against SDK 1.0.0:

| What happened | SDK record |
|---|---|
| a person cancels the task (`tasks/cancel`) | cancelled |
| the call is withdrawn, or stdin closes, in the window after the task exists but before the answer | cancelled |
| the watch body throws `CancellationError`, which cowork's daemon client did on a failed send | cancelled |
| the daemon's far end goes while a call waits | failed, with a Swift type name in front of the person |
| the host exits or crashes (stdin EOF) | untouched |

Only the first is a person. The record alone cannot tell them apart. Separately,
a host's "exit and stop tasks" sends no `tasks/cancel`: stdio just closes.

**Who a session is.** A session named itself by `COWORK_SESSION`, else by its
process id, and nothing set `COWORK_SESSION`. So a plain MCP reconnect made a
session a stranger to its own work: its cancel was refused as
`cancel.not_owned`, its "waiting on you" line went blank, and its attached
workers were stopped the moment the old process went, because the daemon
cannot tell a reconnect from an exit. MCP carries no session id on the wire.
Some hosts put their session id in the server's environment; others have none.

The owner's constraints: exiting the host keeps stopping its attached workers;
a cancel from the host's own timers is treated like any cancel; cowork names
formats, never products, so no host's variable name may appear in the source.
AGENTS.md: every process running as the user is trusted, and a reconnect and
cancel token "would raise the bar without pretending to be a boundary".

## Decision

Cancel:

1. **Only cowork's own `tasks/cancel` handler stops a worker.** It resolves the
   task through the daemon's note, asks the daemon to stop what the task
   watches, and only after the daemon confirms does it end the note and let the
   SDK mark the task cancelled. If the daemon refuses or cannot be reached, the
   cancel is answered with an error in cowork's closed words and the task stays
   working. Cancel on a launch's task, a reply's task or a resume's task all stop
   the worker.
2. **A broken wire never stops a worker.** The daemon client reports a failed
   send as a `WireFault`, not a cancellation; a `CancellationError` from it now
   means only that the caller's own Swift task was cancelled. Watch bodies never
   throw: every ending is a returned result. A "cancelled" the SDK writes on its
   own (withdrawn call, closed stdin) touches no worker.
3. **A lost daemon ends the watch as completed with `isError: true`** and one
   closed sentence (the daemon was lost, this did not stop the dispatch, ask
   status after reconnecting). Never `failed`, never a thrown type name.
4. **Holding a task id is enough to cancel it through `tasks/cancel`**, whatever
   the caller's session label (decision D6). `dispatch_cancel`, by dispatch id
   or by task id, keeps its ownership check: only the owning label may cancel.

Session identity:

5. **The session label comes from environment variable names listed in config**,
   `[general] sessions.label_from`, in order; `COWORK_SESSION` still comes
   first, the first name the session states wins, and the process id stays the
   last resort. A value must be 1 to 256 bytes with no control characters, or
   the next name is tried. The user's config names the host's variable; the
   source names none.
6. **The label is a filing label, not a lock.** It decides default list scope,
   whose waiting workers are named, and which session's hangup stops attached
   workers. It grants nothing a same-user process could not already do.
7. **A labelled session gets a 30 s hangup grace.** When its last connection
   goes, its attached workers are stopped only if the same label has not come
   back within 30 s. Sessions filed by `COWORK_SESSION` or by process id stop
   their attached workers at once, as before.
8. **Exiting the host still stops attached workers**, through the daemon's
   detach rule once the grace runs out. Detached workers are untouched, as before.

## Considered Options

- **The task store as the door**: treat a `working` to `cancelled` write in
  cowork's task store as the person's cancel. Works for a resumed task, but a
  host closing stdin in the accept window writes the same record, so a broken
  wire would stop a worker. Rejected.
- **The watch body as the door**: the body catches its cancellation and asks the
  daemon. Rejected: the SDK has already written "cancelled" before the body
  hears of it, so a failed ask leaves "cancelled" over a live worker; the body is
  also cancelled in the accept-window cases; and a resumed task has no body.
- **A failed task for a lost daemon.** Rejected: only a completed task is
  measured to wake the model, and a thrown error leaks a Swift type name.
- **No label, D6 alone.** Costs nothing, but leaves every per-session view
  broken after every reconnect, and no grace window is possible on a process id.
- **The user's launcher maps the host's variable into `COWORK_SESSION`.** Works
  without code, but is invisible to cowork's use cases and to anyone who
  registers the binary directly.
- **The MCP registration maps it** (variable expansion in the host's server
  config). Rejected: measured to arrive as the literal text, which would file
  every session under one label.
- **Treat the label as an ownership lock**, or open `dispatch_cancel` to every
  label. Rejected both ways: a label can be stated by any same-user process and
  can be inherited wrongly, so it is no lock; but `dispatch_cancel` by id stays
  owned so a model cannot cancel a neighbour's worker it found with list.
- **No grace: a hangup stops attached workers at once.** Rejected: a reconnect
  would cost a worker its run, contradicting
  `daemon.sessions.a-hangup-leaves-the-workers-running`.

## Consequences

Positive:

- "Cancelled" on a task means one thing: a person's (or the host's) cancel was
  accepted and the daemon stopped the worker. A refused cancel never leaves
  "cancelled" over a live worker.
- A flaky socket or a lost daemon is reported, never mistaken for a decision.
- Pressing cancel after a reconnect or resume stops the worker.
- A host that supplies a stable session id keeps its list, its waiting line and
  its attached workers across a reconnect.

Negative and limitations:

- A task id is a bearer handle: anyone holding it can stop the worker. That is
  the token AGENTS.md describes, raising the bar (128 random bits) without being
  a boundary; same-user code is trusted.
- A host that sets no id passes its own environment down, so a label can be
  inherited from whatever started the host and be wrong, not just missing. This
  is why the label is never a lock.
- Hosts without a session id, and host modes that mint a new one (a print-mode
  continue, backgrounding a session, forks), get a new or process-id label; the task id
  still works for them, the per-session views do not.
- The host's "exit and stop tasks" leaves detached workers running, since no
  cancel is sent.
- A host timer that cancels a task (for example its wall clock in wait mode)
  stops the worker.
- Attached workers of a labelled session outlive an exit by up to 30 s.
- Two connections under one label (one session resumed in two terminals) share
  a work list; attached workers stop only when both have gone.
- The dispatch record says "cancelled" both for a person's cancel and for a
  detach, told apart only by its reason text; worth closing into a pair.

Operational:

- A live install needs the host's variable listed in `sessions.label_from` when
  it switches to this version, or sessions fall back to process ids.
- Records written before the change keep their process-id labels.

### Validation And Evidence

Measured while building the migration:

- An SDK 1.0.0 probe server driven with the host's request shapes produced the
  cancel matrix above, and showed that an application `tasks/cancel` handler
  replaces the SDK's default and that a failure before the store write leaves
  the task working.
- With Claude Code 2.1.352, the host's session id (`CLAUDE_CODE_SESSION_ID` in
  that host) was in the server's environment and survived `--resume`, an
  interactive `--continue` and an MCP reconnect; it did not survive a print-mode
  `--continue` or "move to background"; the host overwrites an inherited value.
  opencode 2.5.1 sets no such variable, and its MCP server inherits a long-lived
  service's environment.
- Before D6 was applied, pressing cancel after a reconnect was refused as
  `cancel.not_owned` and the worker ran on; after, the record read cancelled.
- With the real binary: a labelled session back within 10 s kept its worker;
  after the 30 s grace the worker was stopped ("session detached"); an
  unlabelled session's worker stopped at once.

Not measured: that a completed task carrying `isError: true` wakes the model as
a plain completed one does.

Use cases: `tools.sdk-session.only-tasks-cancel-stops-a-launch`,
`daemon.tasks.holding-a-task-stops-its-worker`,
`wire.hello.lineage-is-the-first-configured-name-the-session-states`,
`daemon.sessions.a-hangup-leaves-the-workers-running`,
`daemon.drivers.last-attachment-cancels-attached-workers`.

### Confidence And Revisit Triggers

Revisit if the protocol starts carrying a session id on the wire, if a later SDK
changes its default `tasks/cancel` (seen at the exact-pin upgrade), if a
completed-with-error task turns out not to wake the model, or if real
confinement between same-user processes becomes a goal.

### Related Links

- [ADR 000: Serve MCP through the official Swift SDK](000-serve-mcp-through-the-official-sdk.md)
