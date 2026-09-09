import CoworkToolKit
import CoworkTransport

package func mcpServer(
  input: any ByteChannel,
  output: any ByteChannel,
  host: any SessionHosting,
  handlers: [any ToolHandling],
) -> any ToolServing {
  MCPServer(
    input: input,
    output: output,
    connection: host,
    handlers: handlers,
    resources: host,
    diagnostics: host,
    rendering: host,
    serverInfo: host.serverInfo,
    logger: host.logger,
    introductionFailure: host.introductionFailure,
  )
}
