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
  /// Whether every request says the client runs tasks, as an interactive
  /// Claude Code does and `claude -p` does not.
  public let isDeclaringTasks: Bool
  /// What the SDK session said on stderr.
  public let diagnostics = MemoryDiagnosticLines()
  private let cache = ToolMessageCache()
  private let running: Task<Void, Never>

  public init(
    throughSDK: Bool,
    daemon: any DaemonCalling,
    handlers: [any ToolHandling],
    output: MemoryChannel = MemoryChannel(),
    namingWaitingWorkers: Bool = false,
    acknowledgingRenderedMessages: Bool = false,
    declaringTasks: Bool = false,
    refusedRoles: [String]? = nil,
  ) {
    isThroughSDK = throughSDK
    isDeclaringTasks = declaringTasks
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
        diagnostics: diagnostics,
        refusedRoles: refusedRoles,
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
    send("tools/call", id: id, params: ["name": .string(tool), "arguments": arguments])
  }

  /// Sends any request under `id`, with the `_meta` this rig's client
  /// states, and returns at once.
  public func send(
    _ method: String,
    id: JSON,
    params: [String: JSON],
  ) {
    var params = params
    if isThroughSDK {
      params["_meta"] = .object(isDeclaringTasks ? Self.taskMeta : ToolsRig.statelessMeta)
    }
    let request: JSON = [
      "jsonrpc": "2.0",
      "id": id,
      "method": .string(method),
      "params": .object(params),
    ]
    if let bytes = try? request.bytes() {
      input.arrive(bytes + [10])
    }
  }

  /// Sends a request and waits for its answer, or `.null` when none came.
  public func request(
    _ method: String,
    params: [String: JSON] = [:],
  ) async -> JSON {
    let id = JSON.string(UUID().uuidString)
    send(method, id: id, params: params)
    return await response(id: id)
  }

  /// What a 2026-07-28 client that runs tasks states in every request.
  public static var taskMeta: [String: JSON] {
    var meta = ToolsRig.statelessMeta
    meta["io.modelcontextprotocol/clientCapabilities"] = [
      "extensions": ["io.modelcontextprotocol/tasks": [:]],
    ]
    return meta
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
