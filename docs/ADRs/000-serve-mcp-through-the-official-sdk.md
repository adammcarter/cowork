# ADR 000: Serve MCP through the official Swift SDK, on protocol 2026-07-28 only, with waiting tools as tasks

## Status

Proposed - 2026-12-18

## Context

cowork has served MCP through its own hand-rolled JSON-RPC layer in CoworkMCP
(framing, request ids, batches, version negotiation, cancellation, logging: 529
lines in 16 files). The official swift-sdk reached 1.0.0, implementing protocol
revision 2026-07-28. Keeping a private MCP implementation in step with the
specification is work cowork does not want, and 2026-07-28 brings two things
cowork needs:

- **Tasks.** A tool call can be answered with a task the host polls through
  `tasks/get`, so a long-running worker no longer has to be followed by a
  blocking `dispatch_wait` or by shell commands (`cowork monitor`) handed to the
  model. A completed task wakes the model.
- **The stateless era.** No `initialize`, no ping, and MCP logging deprecated
  (the SDK's log calls do not compile under warnings-as-errors).

Forces that shaped the decision:

- The daemon's socket, its peer-uid check and its typed wire (`SessionAsk` /
  `RegistryResult`) are the trust boundary AGENTS.md describes. Moving MCP
  parsing into the daemon would widen it.
- AGENTS.md: dependencies point from composition toward the engine, "never back
  toward MCP or tools". Tools, ToolKit, the daemon and the engine should not see
  an SDK type.
- An SDK task is "a durable handle, not durable execution": its work runs in the
  serving process and its in-memory store dies with it. A worker can outlive the
  session process, the daemon process and the host's own session, and may run
  for days.
- The SDK's task defaults are wrong for a worker: a 1 h default lifetime and a
  24 h maximum, counted from creation, after which the SDK cancels the task's
  work exactly as a person's cancel would. Creation clamps to the maximum even
  when the default is nil.
- An MCP host, after a resume, keeps polling `tasks/get` for the id it holds,
  and does not stop when told "Unknown task".

Scope: the parent surface (`cowork stdio`, `cowork connect`) and the worker
surface (`cowork worker`). Out of scope: cancel semantics and session identity,
recorded in [ADR 001](001-cancel-and-session-identity.md).

## Decision

1. **The SDK Server lives in the per-session process** (the `cowork stdio` /
   `connect` / `worker` process), where the hand-rolled server sat. The
   daemon, its socket and its typed wire are unchanged; the daemon never imports
   the SDK and never stores an SDK type. The session process carries MCP over
   cowork's own byte-channel transport, which keeps the framing limits the old
   server enforced.
2. **CoworkMCP is a thin adapter and the only production target that imports
   `MCP`.** It builds the SDK server, registers cowork's tools and resources from
   the handler list through the SDK's raw overloads, bridges cowork's JSON to the
   SDK's `Value`, and holds the task store. Argument validation, refusals and
   rendering stay cowork's. Tools, ToolKit, the daemon and the engine name no
   SDK type. The SDK is pinned exactly at 1.0.0.
3. **Protocol 2026-07-28 only, on every surface, workers included, with no
   fallback.** A client asking for an older revision is refused with `-32022`
   (data names the revision requested and the one supported). A host that does
   not speak 2026-07-28 is unsupported; the user updates the host.
4. **A task is a watch until the next thing that needs the caller**: the worker
   ended, the worker asked its caller a question, or its turn ended. The task's
   result is what `dispatch_wait` used to answer. `dispatch_start`, the role
   launch tools, `dispatch_reply` and `dispatch_resume` admit first (a refusal
   is an ordinary error and makes no task), then answer with a task. A reply or
   resume returns a new task, so the next ending arrives too. `backend_prove`
   and the worker's child tools (`tell_parent`, `ask_parent`, `finish`) stay
   plain calls.
5. **Task settings are set on purpose**: default and maximum lifetime nil;
   poll interval 10 s; retention follows the dispatch record. The daemon keeps a
   durable note per task (task id to dispatch, which watch, where it started,
   its ending once known), so any session process answers `tasks/get` for a task
   an earlier one created, and a rebuilt note always reaches an ending.
6. **A caller that does not ask for a task is refused with `-32021`** on the
   launching and waiting tools. Nothing runs inline.
7. **Every parent tool that takes a dispatch id also takes a task id**, resolved
   through the daemon's note; an unknown one is refused as `task.unknown`.
8. **`dispatch_wait`, the `cowork monitor` command and every monitor field are
   removed.** No answer hands the model a shell command.
9. **Diagnostics go to stderr** (one escaped, bounded line per event) **and to
   the task's status line** (the latest event while a task watches). No MCP
   logging capability is declared.

## Considered Options

- **SDK Server in the daemon, over the existing socket.** Would keep in-memory
  tasks across session reconnects while the daemon lives. Rejected: the daemon
  would parse raw MCP from every session, an SDK fault would take down every
  session and attached worker, the dependency rule would need an injected seam,
  and the wire's proven bounds would have to be re-proved. The durable note is
  needed anyway after a daemon handover, so it buys nothing.
- **SDK Server in the daemon over HTTP.** Rejected: a localhost port is open to
  every user on the machine, which fails the trust boundary.
- **A task per whole dispatch.** Rejected: a worker blocked on a question would
  leave the task "working" and nothing would wake the model. Status
  `input_required` goes to the person, not the model.
- **Inline fallback for callers without tasks** (the SDK's own behaviour, and
  the original recommendation). Rejected by the owner: a launch would block the
  caller for the worker's whole life, re-creating `dispatch_wait` in another
  form. cowork supports 1.0.0 and the user updates.
- **SDK default versions for workers, 2026-07-28 for parents.** Rejected by the
  owner in favour of one rule everywhere. The worker programs actually used were
  measured speaking 2026-07-28.
- **Keep `cowork monitor` as a person's tool.** Rejected by the owner: tasks
  carry the whole lifecycle; the status line and `dispatch_status` cover what a
  person needs.
- **MCP logging or OpenTelemetry for diagnostics.** Rejected: logging is
  deprecated and does not compile here; OpenTelemetry is a new dependency for a
  local tool.

## Consequences

Positive:

- cowork no longer maintains an MCP implementation; protocol conformance is the
  SDK's. The hand-rolled code becomes deletable.
- The security boundary is byte-for-byte what it was; an SDK fault costs one
  session, not the daemon.
- A launched worker's question or ending wakes the model without the model
  polling or running shell commands, and a task survives a host resume, a
  session process restart and a daemon restart.
- Long workers are not cut off by SDK defaults.

Negative and limitations:

- Hosts that do not speak 2026-07-28, and callers that do not ask for tasks on
  `tools/call` (for example a headless print-mode host), cannot launch, reply or
  resume through cowork. This is a deliberate narrowing of who cowork serves.
- At accept time the model holds only the task id. Models were seen to reach
  for the host's own local task handle instead; tool descriptions have to say
  which id is meant.
- With no lifetime, the SDK's in-memory store never forgets a task in a
  long-lived session process; the durable note follows record retention.
- The SDK pin is exact; every upgrade is deliberate and re-proves the adapter
  (the SDK pulls in further packages, pinned through `Package.resolved`).
- Several visible details change: refusals for malformed resource arguments use
  the SDK's words, `subscriptions/listen` is acknowledged empty, results gain
  SDK `_meta` fields.
- Use cases pinning the removed surfaces are retired (owner sign-off pending).

Follow-up:

- Done for 1.0.0: the hand-rolled server is deleted, and 1.0.0 serves MCP
  through the SDK alone. CoworkMCP keeps its dependency on CoworkTransport,
  whose byte channels and line framing the SDK's channel transport reads through.
- Measure the host's size cap on a task answer, and task wake under the host's
  code mode, before relying on either.

### Validation And Evidence

Measured while building the migration (host: Claude Code 2.1.352; SDK tag 1.0.0):

- Wake spike: six runs, 246 `tasks/get` at a 2 s poll; a completed task woke the
  model. Hence 10 s, inside the host's 250 ms to 30 s clamp and its recommended
  10 to 30 s for long jobs.
- After a host `--continue`, the host polled `tasks/get` 135 times in about
  40 s against a server answering "Unknown task", and never stopped. Hence the
  durable note and a guaranteed ending.
- A headless print-mode host sent no tasks extension on `tools/call`. Hence
  `-32021` rather than an indefinitely blocking call.
- Idle limit: answered `tasks/get` polls reset the host's 30-minute idle timer;
  logging notifications do not; progress on a plain call does. Hence
  `ask_parent` sends progress on its 15 s heartbeat, only after the daemon
  confirms the question is still open.
- Real use on the branch: a 60 s worker backgrounded and woke the model on
  completion; a worker's question woke the model, which answered with
  `dispatch_reply`; the same task id still answered after an MCP reconnect;
  an opencode 2.5.1 worker used `ask_parent` at 2026-07-28.

Use cases: `tools.sdk-session.a-launch-runs-as-a-task`,
`tools.sdk-session.a-reply-or-resume-runs-as-a-task`,
`tools.sdk-session.a-launch-task-survives-a-restart`,
`tools.sdk-session.every-parent-tool-accepts-a-task-id`,
`tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line`,
`binary.journey.older-protocols-are-refused-on-every-surface`,
`daemon.tasks.a-task-note-survives-a-daemon-restart`,
`daemon.tasks.a-rebuilt-note-always-reaches-an-ending`.

### Confidence And Revisit Triggers

Revisit if a host that cowork must serve cannot speak 2026-07-28 or ask for
tasks, if a later SDK makes task work durable, or if the host changes how it
treats a task's status line or result size.

### Related Links

- [ADR 001: Cancel and session identity](001-cancel-and-session-identity.md)
