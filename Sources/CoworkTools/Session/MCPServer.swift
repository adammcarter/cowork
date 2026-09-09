import CoworkRecords
import CoworkWire
import Foundation

actor MCPServer: ToolServing {
  private let acknowledgingRenderedMessages: Bool
  private let input: any ByteChannel
  private let output: any ByteChannel
  private let wire: ConnectionWire
  private let daemon: any DaemonCalling
  private let hello: SessionHello
  private let handlers: [any ToolHandling]
  private var calls: [RPCID: ActiveCall] = [:]
  private var batches: [UUID: Task<Void, Never>] = [:]
  private var introduction: Task<Greeting, any Error>?
  private var initialized = false
  private var ran = false
  private var closed = false

  init(
    input: any ByteChannel,
    output: any ByteChannel,
    daemon: any DaemonCalling,
    hello: SessionHello,
    handlers: [any ToolHandling]?,
    acknowledgingRenderedMessages: Bool,
  ) {
    self.acknowledgingRenderedMessages = acknowledgingRenderedMessages
    self.input = input
    self.output = output
    wire = ConnectionWire(over: output)
    self.daemon = daemon
    self.hello = hello
    self.handlers = handlers ?? readTools(daemon: daemon, session: hello.origin.session)
  }

  func run() async {
    guard !ran else { return }
    ran = true
    var frames = LineFrames()
    for await chunk in await input.bytes() {
      if Task.isCancelled {
        break
      }
      for frame in frames.take(chunk) {
        guard case let .message(line) = frame, let value = FrameJSON.read(line) else {
          await send(RPCReply.error(-32700, "Invalid JSON or frame"))
          continue
        }
        await receive(value)
      }
    }
    await stop()
  }

  private func receive(_ value: JSON) async {
    guard let items = value.array else {
      _ = await admit(value, emit: true)
      return
    }
    guard !items.isEmpty, items.count <= 1024 else {
      await send(RPCReply.error(-32600, "Invalid batch size"))
      return
    }
    let key = UUID()
    // Admit in wire order; collect concurrently so a held batch never blocks the input reader.
    var tasks: [Task<JSON?, Never>] = []
    for item in items {
      if let task = await admit(item, emit: false) {
        tasks.append(task)
      }
    }
    batches[key] = Task {
      var responses: [JSON] = []
      for task in tasks {
        if let response = await task.value {
          responses.append(response)
        }
      }
      if !responses.isEmpty {
        await send(.array(responses))
      }
      batches[key] = nil
    }
  }

  private func admit(_ value: JSON, emit: Bool) async -> Task<JSON?, Never>? {
    guard value.object != nil, value["jsonrpc"] == "2.0" else {
      return await immediate(RPCReply.error(-32600, "Invalid request"), emit: emit)
    }
    // This server currently originates no requests. Unsolicited responses are harmless.
    if value.object?["result"] != nil || value.object?["error"] != nil {
      return nil
    }
    guard let method = value["method"].string else {
      return await immediate(RPCReply.error(-32600, "Missing method"), emit: emit)
    }
    guard let rawID = value.object?["id"] else {
      notification(method, params: value["params"])
      return nil
    }
    guard let id = RPCID(rawID) else {
      return await immediate(RPCReply.error(-32600, "Invalid request id"), emit: emit)
    }
    guard calls[id] == nil, calls.count < 1024 else {
      return await immediate(
        RPCReply.error(-32600, "Duplicate id or too many pending requests", id: id.json),
        emit: emit,
      )
    }
    let generation = UUID()
    let task = Task { () -> JSON? in
      let response = await handle(method, params: value["params"], id: id)
      guard !Task.isCancelled, !closed else { return nil }
      if emit {
        await send(response)
      }
      if calls[id]?.generation == generation {
        calls[id] = nil
      }
      return response
    }
    calls[id] = ActiveCall(generation: generation, task: task, method: method)
    return task
  }

  private func immediate(_ value: JSON, emit: Bool) async -> Task<JSON?, Never> {
    if emit {
      await send(value)
    }
    return Task { value }
  }

  private func notification(_ method: String, params: JSON) {
    guard method == "notifications/cancelled" || method == "$/cancelRequest" else { return }
    let raw = method == "notifications/cancelled" ? params["requestId"] : params["id"]
    guard let id = RPCID(raw), let call = calls[id], call.method != "initialize" else { return }
    calls[id] = nil
    call.task.cancel()
  }

  private func handle(_ method: String, params: JSON, id: RPCID) async -> JSON {
    if method == "initialize" {
      return await initialize(params, id: id)
    }
    if method == "ping" {
      return RPCReply.result([:], id: id.json)
    }
    if method == "tools/list" {
      return RPCReply.result(["tools": .array(handlers.map(\.schema))], id: id.json)
    }
    guard method == "tools/call" else {
      return RPCReply.error(-32601, "Method not found: \(Excerpt.of(method))", id: id.json)
    }
    return await call(params, id: id)
  }

  private func introduce() async throws {
    if introduction == nil {
      introduction = Task { try await daemon.attach(hello) }
    }
    guard let introduction else { throw WireFault.theWireHasBeenLetGo }
    let greeting = try await introduction.value
    guard case .serving = greeting else { throw ToolFailure(message: greeting.plainWords) }
  }

  private func initialize(_ params: JSON, id: RPCID) async -> JSON {
    guard let version = params["protocolVersion"].string, params["capabilities"].object != nil,
          params["clientInfo"]["name"].string != nil,
          params["clientInfo"]["version"].string != nil
    else {
      return RPCReply.error(-32602, "Invalid initialize parameters", id: id.json)
    }
    guard !initialized else { return RPCReply.error(-32600, "Already initialized", id: id.json) }
    initialized = true
    do { try await introduce() } catch { return RPCReply.error(
      -32001,
      "Daemon introduction failed",
      id: id.json,
    ) }
    let versions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
    return RPCReply.result([
      "protocolVersion": .string(versions.contains(version) ? version : "2025-11-25"),
      "capabilities": ["tools": [:]],
      "serverInfo": ["name": "cowork", "version": "0.2.0"],
    ], id: id.json)
  }

  private func call(_ params: JSON, id: RPCID) async -> JSON {
    guard let name = params["name"].string,
          let handler = handlers.first(where: { $0.name == name }),
          params.object?["arguments"] == nil || params["arguments"].object != nil
    else {
      return RPCReply.error(-32602, "Unknown tool or invalid arguments", id: id.json)
    }
    let token = params["_meta"].object?["progressToken"]
    if let token, RPCID(token) == nil {
      return RPCReply.error(-32602, "Invalid progress token", id: id.json)
    }
    do { try await introduce() } catch { return RPCReply.result(
      ToolResult(failure: "fault", message: "Daemon introduction failed").value,
      id: id.json,
    ) }
    if let token {
      await progress(token, completed: false)
    }
    let result = await handler.call(arguments: params.object?["arguments"] ?? [:])
    if let token, !Task.isCancelled {
      await progress(token, completed: true)
    }
    return RPCReply.result(result.value, id: id.json)
  }

  private func progress(_ token: JSON, completed: Bool) async {
    await send([
      "jsonrpc": "2.0", "method": "notifications/progress",
      "params": ["progressToken": token, "progress": completed ? 1 : 0, "total": 1],
    ])
  }

  private func send(_ value: JSON) async {
    guard !closed, let bytes = try? value.bytes() else { return }
    do {
      if bytes.count > LineFrames.ceiling {
        try await wire
          .send(RPCReply.error(-32603, "Answer exceeds frame ceiling", id: value["id"]).bytes())
      } else {
        try await wire.send(bytes)
        await acknowledge(value)
      }
    } catch {
      closed = true
      await input.letGo()
    }
  }

  private func acknowledge(_ value: JSON) async {
    guard acknowledgingRenderedMessages else { return }
    if let batch = value.array {
      for item in batch {
        await acknowledge(item)
      }
      return
    }
    let fields = value["result"]["structuredContent"]
    guard let spelling = fields["id"].string, let id = DispatchID(spelling),
          let count = fields["conversation"]["observed-messages"].integer,
          let observed = Int(exactly: count), observed >= 0 else { return }
    _ = try? await daemon.call(.showed(request: UUID().uuidString, id: id, count: observed))
  }

  private func stop() async {
    closed = true
    let pending = calls.values.map(\.task)
    for task in pending {
      task.cancel()
    }
    introduction?.cancel()
    await daemon.close()
    await output.letGo()
    await input.letGo()
    for task in pending {
      _ = await task.value
    }
    calls.removeAll()
    for task in batches.values {
      await task.value
    }
    batches.removeAll()
  }
}
