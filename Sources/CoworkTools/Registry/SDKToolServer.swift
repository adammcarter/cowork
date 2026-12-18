import CoworkDaemon
import CoworkMCP
import CoworkToolKit
import CoworkTransport

/// The session `toolServer` builds, answered through the official MCP SDK at
/// protocol 2026-07-28 instead of the hand-rolled server.
///
/// The host, handlers and rendering are the same values; only the server in
/// front of them differs. A worker's session passes its `hangUp`, and then
/// answers what it admitted before it leaves, as `toolServer` does; `clock`
/// bounds that wait. Diagnostics are written to `diagnostics`, stderr unless
/// a test keeps them. `refusedRoles`, the warnings of the role files the
/// session read as it started, are said there once as the session starts, and
/// never again when its tasks read the daemon.
///
/// Every tool and the transcript template that take a dispatch id take a task
/// id here too, read through the task's note; the hand-rolled server does not.
public func sdkToolServer(
  input: any ByteChannel,
  output: any ByteChannel,
  daemon: any DaemonCalling,
  hello: SessionHello,
  handlers: [any ToolHandling]? = nil,
  acknowledgingRenderedMessages: Bool = false,
  hangUp: (any HangUpNoticing)? = nil,
  namingWaitingWorkers: Bool = false,
  clock: any Clock<Duration> = ContinuousClock(),
  diagnostics: any DiagnosticWriting = StandardErrorLines(),
  refusedRoles: [String]? = nil,
) -> any ToolServing {
  sdkServer(
    input: input,
    output: output,
    host: ToolSession(
      daemon: daemon,
      hello: hello,
      acknowledgingRenderedMessages: acknowledgingRenderedMessages,
      namingWaitingWorkers: namingWaitingWorkers,
      resolvingTasks: TaskNoteResolver(daemon: daemon),
      rolesReported: refusedRoles != nil,
    ),
    handlers: TaskAddressing.accepting(
      handlers ?? readTools(daemon: daemon, session: hello.origin.session),
      resolver: TaskNoteResolver(daemon: daemon),
    ),
    hangUp: hangUp,
    clock: clock,
    diagnostics: diagnostics,
    opening: (refusedRoles ?? []).map(SessionDiagnostic.refusing),
  )
}
