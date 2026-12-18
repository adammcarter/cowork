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
/// bounds that wait.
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
) -> any ToolServing {
  sdkServer(
    input: input,
    output: output,
    host: ToolSession(
      daemon: daemon,
      hello: hello,
      acknowledgingRenderedMessages: acknowledgingRenderedMessages,
      namingWaitingWorkers: namingWaitingWorkers,
    ),
    handlers: handlers ?? readTools(daemon: daemon, session: hello.origin.session),
    hangUp: hangUp,
    clock: clock,
  )
}
