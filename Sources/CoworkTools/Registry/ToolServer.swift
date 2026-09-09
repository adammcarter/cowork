import CoworkDaemon
import CoworkMCP
import CoworkToolKit
import CoworkTransport

public func toolServer(
  input: any ByteChannel,
  output: any ByteChannel,
  daemon: any DaemonCalling,
  hello: SessionHello,
  handlers: [any ToolHandling]? = nil,
  acknowledgingRenderedMessages: Bool = false,
  hangUp: (any HangUpNoticing)? = nil,
  namingWaitingWorkers: Bool = false,
) -> any ToolServing {
  mcpServer(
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
  )
}
