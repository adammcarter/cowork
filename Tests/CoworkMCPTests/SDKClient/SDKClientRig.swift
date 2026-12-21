import CoworkTools
import MCP
import TestSupport

/// A parent session served through cowork's own channel transport and
/// driven by the official SDK's `Client`, so a test reads answers as the
/// SDK decodes them rather than as frames it wrote by hand.
struct SDKClientRig {
  let client: Client
  let connection: Client.ConnectionInfo
  let daemon: MemoryToolDaemon
  private let session: ServedSessionRig
  private let bridge: ChannelBridge

  /// Serves the caller's tools over `daemon` and connects a client to them
  /// at 2026-07-28, the one version cowork serves.
  static func connected(to daemon: MemoryToolDaemon = MemoryToolDaemon()) async throws -> Self {
    let name = ToolsRig.hello.origin.session
    let handlers = readTools(daemon: daemon, session: name)
      + writeTools(daemon: daemon, session: name)
    let session = ServedSessionRig(daemon: daemon, handlers: handlers)
    let (clientEnd, serverEnd) = InMemoryTransport.makePair()
    let bridge = try await ChannelBridge(serverEnd, input: session.input, output: session.output)
    let client = Client(
      name: "test",
      version: "1",
      configuration: [.stateless(version: Version.v2026_07_28)],
    )
    let connection = try await client.connect(transport: clientEnd)
    return Self(
      client: client,
      connection: connection,
      daemon: daemon,
      session: session,
      bridge: bridge,
    )
  }

  /// The client hangs up; returns once the session has ended.
  func close() async {
    await client.disconnect()
    await session.close()
    bridge.close()
  }
}
