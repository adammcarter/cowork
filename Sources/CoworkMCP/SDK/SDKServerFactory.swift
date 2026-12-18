import CoworkToolKit
import CoworkTransport

/// The same session `mcpServer` serves, answered by the official MCP SDK.
///
/// Protocol 2026-07-28 only: tools and transcript resources. The handlers, schemas, argument
/// validation and result rendering are the ones the hand-rolled server uses;
/// what changes is who speaks JSON-RPC. The framing and the admission limits
/// the old server holds are carried in front of the SDK by `ChannelTransport`.
///
/// A session given a `hangUp` is a worker's: on end of input it announces the
/// hang-up and answers every call it admitted before it leaves, for at most
/// `ChannelTransport.drainBound` on `clock`. Without one, end of input ends
/// the session and cancels its calls, as it always has.
///
/// What the session notices is said on `diagnostics`, one line per event,
/// and never through MCP logging, which this session does not offer;
/// `opening` is said there before the first request is read.
package func sdkServer(
  input: any ByteChannel,
  output: any ByteChannel,
  host: any SessionHosting,
  handlers: [any ToolHandling],
  hangUp: (any HangUpNoticing)? = nil,
  clock: any Clock<Duration> = ContinuousClock(),
  diagnostics: any DiagnosticWriting = StandardErrorLines(),
  opening: [any DiagnosticReporting] = [],
) -> any ToolServing {
  SDKSession(
    transport: ChannelTransport(
      input: input,
      output: output,
      rendering: host,
      hangUp: hangUp,
      clock: clock,
    ),
    host: host,
    handlers: handlers,
    diagnostics: diagnostics,
    opening: opening,
    clock: clock,
  )
}
