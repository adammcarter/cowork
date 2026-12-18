import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

public struct ToolsRig: Sendable {
  public let channel = MemoryChannel()
  public let daemon = MemoryToolDaemon()
  private let cache = ToolMessageCache()
  private let running: Task<Void, Never>
  /// Whether the session is the SDK's, which serves 2026-07-28 only: every
  /// request then carries the protocol version and client in its `_meta`.
  private let isStateless: Bool

  public init(
    custom: [any ToolHandling]? = nil,
    throughSDK: Bool = false,
  ) {
    isStateless = throughSDK
    let server = throughSDK
      ? sdkToolServer(
        input: channel,
        output: channel,
        daemon: daemon,
        hello: Self.hello,
        handlers: custom,
        diagnostics: MemoryDiagnosticLines(),
      )
      : toolServer(
        input: channel,
        output: channel,
        daemon: daemon,
        hello: Self.hello,
        handlers: custom,
      )
    running = Task { await server.run() }
  }

  /// What a 2026-07-28 client puts in every request's `_meta`.
  public static let statelessMeta: [String: JSON] = [
    "io.modelcontextprotocol/protocolVersion": "2026-07-28",
    "io.modelcontextprotocol/clientInfo": ["name": "test", "version": "1"],
    "io.modelcontextprotocol/clientCapabilities": [:],
  ]

  public static let id = "d_00000000000000000000000001"
  public static var record: Record {
    var generator = SeededGenerator(seed: 1)
    return Record(
      id: DispatchID(id) ?? DispatchID(minting: &generator, at: 1),
      backend: "backend",
      intent: "Read testing",
      origin: hello.origin,
      startedAt: Date(timeIntervalSince1970: 0),
      // A dispatch a caller can read is one a worker was handed: without a
      // registered spawn the record would read queued, which is a different
      // dispatch from the one these fixtures mean.
      pid: 4242,
    )
  }

  public static var hello: SessionHello {
    SessionHello(
      processID: 123,
      workingDirectory: "/work",
      environment: ["COWORK_SESSION": "session-one"],
      recordsPath: "/records",
      configurationPath: "/config",
      build: "test",
      executablePath: "/test",
    )
  }

  public var messages: [JSON] {
    cache.read(channel.pushed)
  }

  public func send(_ value: JSON) async {
    if let bytes = try? value.bytes() {
      channel.arrive(bytes + [10])
    }
  }

  public func response(
    id: JSON,
    within bound: Duration = .default,
  ) async -> JSON {
    _ = await eventually(within: bound) {
      messages.contains { $0["id"] == id && $0["method"] == nil }
    }
    return messages.first { $0["id"] == id && $0["method"] == nil } ?? .null
  }

  public func request(
    _ method: String,
    params: JSON = [:],
    within bound: Duration = .default,
  ) async -> JSON {
    let id = JSON.string(UUID().uuidString)
    var params = params
    if isStateless, var fields = params.object {
      let meta = (fields["_meta"]?.object ?? [:]).merging(Self.statelessMeta) { own, _ in own }
      fields["_meta"] = .object(meta)
      params = .object(fields)
    }
    await send(["jsonrpc": "2.0", "id": id, "method": .string(method), "params": params])
    return await response(id: id, within: bound)
  }

  public func initialize(version: String = "2025-06-18") async -> JSON {
    await request("initialize", params: [
      "protocolVersion": .string(version),
      "capabilities": [:],
      "clientInfo": ["name": "test", "version": "1"],
    ])
  }

  public func call(
    _ tool: String,
    arguments: JSON = [:],
    meta: JSON = [:],
    within bound: Duration = .default,
  ) async -> JSON {
    await request(
      "tools/call",
      params: ["name": .string(tool), "arguments": arguments, "_meta": meta],
      within: bound,
    )
  }

  public func sendCall(_ tool: String, id: JSON, arguments: JSON) async {
    await send([
      "jsonrpc": "2.0",
      "id": id,
      "method": "tools/call",
      "params": ["name": .string(tool), "arguments": arguments],
    ])
  }

  public func close() async {
    channel.hangUp()
    await running.value
  }
}
