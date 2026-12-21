import CoworkContract
import CoworkMCP
import CoworkToolKit
import CoworkTransport

/// cowork's session, answered through the official MCP SDK at protocol
/// 2026-07-28.
///
/// A worker's session passes its `hangUp`, and then answers what it admitted
/// before it leaves; `clock` bounds that wait. Diagnostics are written to `diagnostics`, stderr unless
/// a test keeps them.
///
/// A worker's session, the one given a `hangUp`, tells the client's model how
/// to tell, ask and finish; a caller's how to launch, address and read.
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
      failures: SessionFailureLines(lines: diagnostics),
      // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#chosen
      instructions: hangUp == nil ? SessionInstructions.caller : SessionInstructions.worker,
      // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#chosen
      // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#chosen
      skills: hangUp == nil ? EmbeddedSkills.all : [],
      // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#chosen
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
  )
}
