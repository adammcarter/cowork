import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// One worker's tool server over a memory channel, served by the hand-rolled
/// server or through the official SDK, with the hang-up a worker session holds.
public struct WorkerRig: Sendable {
  public let channel = MemoryChannel()
  public let daemon = MemoryToolDaemon()
  public let hangUp = HangUp()
  private let cache = ToolMessageCache()
  private let running: Task<Void, Never>
  private let isStateless: Bool

  public init(
    throughSDK: Bool,
    clock: any Clock<Duration> = ContinuousClock(),
    custom: [any ToolHandling]? = nil,
  ) {
    isStateless = throughSDK
    let handlers = custom ?? childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
      hangUp: hangUp,
      clock: clock,
    )
    let server = throughSDK
      ? sdkToolServer(
        input: channel,
        output: channel,
        daemon: daemon,
        hello: ToolsRig.hello,
        handlers: handlers,
        acknowledgingRenderedMessages: true,
        hangUp: hangUp,
        clock: clock,
      )
      : toolServer(
        input: channel,
        output: channel,
        daemon: daemon,
        hello: ToolsRig.hello,
        handlers: handlers,
        acknowledgingRenderedMessages: true,
        hangUp: hangUp,
      )
    running = Task { await server.run() }
  }

  public var messages: [JSON] {
    cache.read(channel.pushed)
  }

  /// The progress notifications sent so far, their `params` only.
  public var progress: [JSON] {
    messages
      .filter { $0["method"] == "notifications/progress" }
      .map { $0["params"] }
  }

  /// Ready for a first call: the hand-rolled server is initialized, the SDK
  /// one needs nothing.
  public func open() async {
    if !isStateless {
      _ = await request("initialize", params: [
        "protocolVersion": "2025-06-18",
        "capabilities": [:],
        "clientInfo": ["name": "harness", "version": "1"],
      ])
    }
  }

  public func send(_ value: JSON) async {
    if let bytes = try? value.bytes() {
      channel.arrive(bytes + [10])
    }
  }

  /// A `tools/call` under `id`, with `meta` and, through the SDK, what a
  /// 2026-07-28 client puts in every request's `_meta`.
  public func sendCall(
    _ tool: String,
    id: JSON,
    arguments: JSON = [:],
    meta: [String: JSON] = [:],
  ) async {
    let stated = isStateless ? meta.merging(ToolsRig.statelessMeta) { own, _ in own } : meta
    await send([
      "jsonrpc": "2.0",
      "id": id,
      "method": "tools/call",
      "params": ["name": .string(tool), "arguments": arguments, "_meta": .object(stated)],
    ])
  }

  public func response(id: JSON) async -> JSON {
    _ = await eventually {
      messages.contains { $0["id"] == id && $0["method"] == nil }
    }
    return messages.first { $0["id"] == id && $0["method"] == nil } ?? .null
  }

  public func request(_ method: String, params: JSON = [:]) async -> JSON {
    let id = JSON.string(UUID().uuidString)
    var params = params
    if isStateless, var fields = params.object {
      let meta = (fields["_meta"]?.object ?? [:]).merging(ToolsRig.statelessMeta) { own, _ in own }
      fields["_meta"] = .object(meta)
      params = .object(fields)
    }
    await send(["jsonrpc": "2.0", "id": id, "method": .string(method), "params": params])
    return await response(id: id)
  }

  /// The harness closes the server's stdin; stdout stays open.
  public func hangUpInput() {
    channel.hangUp()
  }

  /// Waits for the session to end on its own.
  public func ended() async {
    await running.value
  }
}
