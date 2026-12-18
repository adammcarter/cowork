import CoworkToolKit
import CoworkTransport

/// A session answered by the official MCP SDK.
///
/// Protocol 2026-07-28 only: tools and transcript resources. The handlers,
/// schemas, argument validation and result rendering are cowork's; the SDK
/// speaks JSON-RPC. cowork's framing and admission limits stand in front of
/// the SDK in `ChannelTransport`.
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
