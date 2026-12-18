import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// One parent session served either by the hand-rolled server or through the
/// official SDK, over a daemon the test chooses, with input and output kept
/// apart so a test can starve, fail or watch the write on its own.
///
/// The hand-rolled server is not initialized first: it answers a tools/call
/// without it, and an initialize answer would queue ahead of the write a test
/// means to hold.
public struct ServedSessionRig: Sendable {
  public let input = MemoryChannel()
  public let output: MemoryChannel
  public let isThroughSDK: Bool
  private let cache = ToolMessageCache()
  private let running: Task<Void, Never>

  public init(
    throughSDK: Bool,
    daemon: any DaemonCalling,
    handlers: [any ToolHandling],
    output: MemoryChannel = MemoryChannel(),
    namingWaitingWorkers: Bool = false,
    acknowledgingRenderedMessages: Bool = false,
  ) {
    isThroughSDK = throughSDK
    self.output = output
    let server = throughSDK
      ? sdkToolServer(
        input: input,
        output: output,
        daemon: daemon,
        hello: ToolsRig.hello,
        handlers: handlers,
        acknowledgingRenderedMessages: acknowledgingRenderedMessages,
        namingWaitingWorkers: namingWaitingWorkers,
      )
      : toolServer(
        input: input,
        output: output,
        daemon: daemon,
        hello: ToolsRig.hello,
        handlers: handlers,
        acknowledgingRenderedMessages: acknowledgingRenderedMessages,
        namingWaitingWorkers: namingWaitingWorkers,
      )
    running = Task {
      await server.run()
    }
  }

  /// Every whole message written so far.
  public var messages: [JSON] {
    cache.read(output.pushed)
  }

  /// Sends a tools/call under `id` and returns at once, without waiting for
  /// its answer. Through the SDK it carries the 2026-07-28 `_meta`.
  public func send(
    _ tool: String,
    id: JSON,
    arguments: JSON = [:],
  ) {
    var params: [String: JSON] = ["name": .string(tool), "arguments": arguments]
    if isThroughSDK {
      params["_meta"] = .object(ToolsRig.statelessMeta)
    }
    let request: JSON = [
      "jsonrpc": "2.0",
      "id": id,
      "method": "tools/call",
      "params": .object(params),
    ]
    if let bytes = try? request.bytes() {
      input.arrive(bytes + [10])
    }
  }

  /// Calls `tool` and waits for its answer, or `.null` when none came.
  public func call(
    _ tool: String,
    arguments: JSON = [:],
  ) async -> JSON {
    let id = JSON.string(UUID().uuidString)
    send(tool, id: id, arguments: arguments)
    return await response(id: id)
  }

  public func response(id: JSON) async -> JSON {
    _ = await eventually {
      messages.contains { $0["id"] == id && $0["method"] == nil }
    }
    return messages.first { $0["id"] == id && $0["method"] == nil } ?? .null
  }

  /// The caller hangs up; returns once the session has ended.
  public func close() async {
    input.hangUp()
    await running.value
  }
}
