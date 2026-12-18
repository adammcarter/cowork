import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// One parent session served through the official SDK, over a daemon the
/// test chooses, with input and output kept apart so a test can starve, fail
/// or watch the write on its own.
public struct ServedSessionRig: Sendable {
  public let input = MemoryChannel()
  public let output: MemoryChannel
  /// Whether every request says the client runs tasks, as an interactive
  /// Claude Code does and `claude -p` does not.
  public let isDeclaringTasks: Bool
  /// What the SDK session said on stderr.
  public let diagnostics = MemoryDiagnosticLines()
  private let cache = ToolMessageCache()
  private let running: Task<Void, Never>
  private let finished = Tally()

  public init(
    daemon: any DaemonCalling,
    handlers: [any ToolHandling],
    output: MemoryChannel = MemoryChannel(),
    namingWaitingWorkers: Bool = false,
    acknowledgingRenderedMessages: Bool = false,
    declaringTasks: Bool = false,
    refusedRoles: [String]? = nil,
    clock: any Clock<Duration> = ContinuousClock(),
  ) {
    isDeclaringTasks = declaringTasks
    self.output = output
    let server = sdkToolServer(
      input: input,
      output: output,
      daemon: daemon,
      hello: ToolsRig.hello,
      handlers: handlers,
      acknowledgingRenderedMessages: acknowledgingRenderedMessages,
      namingWaitingWorkers: namingWaitingWorkers,
      clock: clock,
      diagnostics: diagnostics,
      refusedRoles: refusedRoles,
    )
    running = Task { [finished] in
      await server.run()
      finished.add("ended")
    }
  }

  /// Every whole message written so far.
  public var messages: [JSON] {
    cache.read(output.pushed)
  }

  /// Sends a tools/call under `id` and returns at once, without waiting for
  /// its answer. It carries the 2026-07-28 `_meta`.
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
    params["_meta"] = .object(isDeclaringTasks ? Self.taskMeta : ToolsRig.statelessMeta)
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

  /// What `tasks/get` answers for `id` once its watch has made the read
  /// that settles it.
  ///
  /// The watch reads the note, then sleeps a lap on `clock`. If the read it
  /// last made did not settle the note, this waits until the watch and the
  /// diagnostics beside it (`sleepers` in all) are parked, turns the clock
  /// one lap, and waits for the read that lap buys. No wait here is paced by
  /// the wall clock; only the SDK's own hand-off of the answer is polled.
  public func settled(
    task id: String,
    clock: ManualClock,
    daemon: MockTaskDaemon,
    sleepers: Int = 2,
  ) async -> JSON {
    await daemon.asked("readTask", times: 1)
    if await daemon.notes[id]?.progress.isTerminal != true {
      let reads = await daemon.count("readTask")
      await clock.advance(by: .seconds(2), onceParked: sleepers)
      await daemon.asked("readTask", times: reads + 1)
    }
    _ = await eventually(within: .seconds(10)) {
      await request("tasks/get", params: ["taskId": .string(id)])["result"]["status"]
        != "working"
    }
    return await request("tasks/get", params: ["taskId": .string(id)])["result"]
  }

  /// The caller hangs up; returns once the session has ended.
  public func close() async {
    input.hangUp()
    await finished.reach("ended", 1)
    if Task.isCancelled {
      running.cancel()
    }
  }
}
