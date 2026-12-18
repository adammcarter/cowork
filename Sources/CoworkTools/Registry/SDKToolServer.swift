import CoworkDaemon
import CoworkMCP
import CoworkToolKit
import CoworkTransport

/// The session `toolServer` builds, answered through the official MCP SDK at
/// protocol 2026-07-28 instead of the hand-rolled server.
///
/// The host, handlers and rendering are the same values; only the server in
/// front of them differs. A worker's session is not served this way yet: it
/// has no hang-up drain here, so this is for a parent session only.
public func sdkToolServer(
  input: any ByteChannel,
  output: any ByteChannel,
  daemon: any DaemonCalling,
  hello: SessionHello,
  handlers: [any ToolHandling]? = nil,
  acknowledgingRenderedMessages: Bool = false,
  namingWaitingWorkers: Bool = false,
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
  )
}
