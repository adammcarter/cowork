import CoworkDaemon
import CoworkMCP
import CoworkToolKit
import CoworkTransport

/// cowork's session, answered through the official MCP SDK at protocol
/// 2026-07-28.
///
/// A worker's session passes its `hangUp`, and then answers what it admitted
/// before it leaves; `clock` bounds that wait. Diagnostics are written to `diagnostics`, stderr unless
/// a test keeps them. `refusedRoles`, the warnings of the role files the
/// session read as it started, are said there once as the session starts, and
/// never again when its tasks read the daemon.
///
/// Every tool and the transcript template that take a dispatch id take a task
/// id too, read through the task's note.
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
      failures: SessionFailureLines(lines: diagnostics),
    ),
    handlers: TaskAddressing.accepting(
      handlers ?? readTools(
        daemon: daemon,
        session: hello.origin.session,
        failures: SessionFailureLines(lines: diagnostics),
      ),
      resolver: TaskNoteResolver(daemon: daemon),
      failures: SessionFailureLines(lines: diagnostics),
    ),
    hangUp: hangUp,
    clock: clock,
    diagnostics: diagnostics,
    opening: (refusedRoles ?? []).map(SessionDiagnostic.refusing),
  )
}
