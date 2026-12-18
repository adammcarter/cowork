import CoworkToolKit
import CoworkTransport

/// The same session `mcpServer` serves, answered by the official MCP SDK.
///
/// Protocol 2026-07-28 only: tools and transcript resources. The handlers, schemas, argument
/// validation and result rendering are the ones the hand-rolled server uses;
/// what changes is who speaks JSON-RPC. The framing and the admission limits
/// the old server holds are carried in front of the SDK by `ChannelTransport`.
package func sdkServer(
  input: any ByteChannel,
  output: any ByteChannel,
  host: any SessionHosting,
  handlers: [any ToolHandling],
) -> any ToolServing {
  SDKSession(
    transport: ChannelTransport(
      input: input,
      output: output,
      rendering: host,
    ),
    host: host,
    handlers: handlers,
  )
}
