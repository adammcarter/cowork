import CoworkToolKit
import CoworkTransport
import Foundation

actor MCPServer: ToolServing {
  let input: any ByteChannel
  let output: any ByteChannel
  let wire: ConnectionWire
  let connection: any SessionConnecting
  let rendering: any ResultRendering
  let serverInfo: JSON
  let logger: String
  let introductionFailure: String
  let handlers: [any ToolHandling]
  let resources: any ResourceServing
  let diagnostics: any DiagnosticSampling
  /// Present on a session that must ANSWER what it admitted before it leaves.
  /// Absent on an ordinary one, which cancels its in-flight calls on end of
  /// input as it always has.
  let hangUp: (any HangUpNoticing)?
  var diagnosticTask: Task<Void, Never>?
  var logLevel: DiagnosticLevel?
  var calls: [RPCID: ActiveCall] = [:]
  var batches: [UUID: Task<Void, Never>] = [:]
  var introduction: Task<Void, any Error>?
  var initialized = false
  var ran = false
  var closed = false

  init(
    input: any ByteChannel,
    output: any ByteChannel,
    connection: any SessionConnecting,
    handlers: [any ToolHandling],
    resources: any ResourceServing,
    diagnostics: any DiagnosticSampling,
    rendering: any ResultRendering,
    serverInfo: JSON,
    logger: String,
    introductionFailure: String,
    hangUp: (any HangUpNoticing)? = nil,
  ) {
    self.hangUp = hangUp
    self.input = input
    self.output = output
    wire = ConnectionWire(over: output)
    self.connection = connection
    self.handlers = handlers
    self.resources = resources
    self.diagnostics = diagnostics
    self.rendering = rendering
    self.serverInfo = serverInfo
    self.logger = logger
    self.introductionFailure = introductionFailure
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

  func receive(_ value: JSON) async {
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

  func admit(_ value: JSON, emit: Bool) async -> Task<JSON?, Never>? {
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

  func immediate(_ value: JSON, emit: Bool) async -> Task<JSON?, Never> {
    if emit {
      await send(value)
    }
    return Task { value }
  }

  func notification(_ method: String, params: JSON) {
    guard method == "notifications/cancelled" || method == "$/cancelRequest" else { return }
    let raw = method == "notifications/cancelled" ? params["requestId"] : params["id"]
    guard let id = RPCID(raw), let call = calls[id], call.method != "initialize" else { return }
    calls[id] = nil
    call.task.cancel()
  }

  func handle(_ method: String, params: JSON, id: RPCID) async -> JSON {
    if method == "initialize" {
      return await initialize(params, id: id)
    }
    if method == "ping" {
      return RPCReply.result([:], id: id.json)
    }
    if method == "tools/list" {
      return RPCReply.result(["tools": .array(handlers.map(\.schema))], id: id.json)
    }
    if method == "logging/setLevel" {
      return await setLogLevel(params, id: id)
    }
    if method == "resources/templates/list" {
      return RPCReply.result(resources.templates, id: id.json)
    }
    if method == "resources/list" || method == "resources/read" {
      do { try await introduce() } catch {
        return RPCReply.error(-32001, introductionFailure, id: id.json)
      }
      return await method == "resources/list" ? resources.list(params, id: id) : resources.read(
        params,
        id: id,
      )
    }
    guard method == "tools/call" else {
      return RPCReply.error(-32601, "Method not found: \(Excerpt.of(method))", id: id.json)
    }
    return await call(params, id: id)
  }

  func introduce() async throws {
    if introduction == nil {
      introduction = Task { try await connection.introduce() }
    }
    guard let introduction else { throw WireFault.theWireHasBeenLetGo }
    try await introduction.value
  }

  func initialize(_ params: JSON, id: RPCID) async -> JSON {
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
      introductionFailure,
      id: id.json,
    ) }
    let versions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
    return RPCReply.result([
      "protocolVersion": .string(versions.contains(version) ? version : "2025-11-25"),
      "capabilities": ["tools": [:], "resources": [:], "logging": [:]],
      "serverInfo": serverInfo,
    ], id: id.json)
  }

  func call(_ params: JSON, id: RPCID) async -> JSON {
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
      ToolResult(failure: "fault", message: introductionFailure).value,
      id: id.json,
    ) }
    if let token {
      await progress(token, completed: false)
    }
    let result = await handler.call(arguments: params.object?["arguments"] ?? [:])
    if let token, !Task.isCancelled {
      await progress(token, completed: true)
    }
    return await RPCReply.result(rendering.withDirectives(result, tool: name), id: id.json)
  }

  func progress(_ token: JSON, completed: Bool) async {
    await send([
      "jsonrpc": "2.0", "method": "notifications/progress",
      "params": ["progressToken": token, "progress": completed ? 1 : 0, "total": 1],
    ])
  }

  func send(_ value: JSON) async {
    guard !closed, let bytes = try? value.bytes() else { return }
    do {
      if bytes.count > LineFrames.ceiling {
        try await wire
          .send(RPCReply.error(-32603, "Answer exceeds frame ceiling", id: value["id"]).bytes())
      } else {
        try await wire.send(bytes)
        await rendering.acknowledge(value)
      }
    } catch {
      closed = true
      await input.letGo()
    }
  }

  func stop() async {
    // ANSWER FIRST, LEAVE SECOND. The reply channel outlives the read channel —
    // stdin's EOF says nothing about stdout — so a call already admitted can
    // still be finished and still be replied to. `closed` stays false through
    // the drain, because it is the flag that suppresses the send.
    if let hangUp {
      await hangUp.hangUp()
      for task in calls.values.map(\.task) {
        _ = await task.value
      }
      // A batched call's reply is written by its batch rather than by itself,
      // so joining the calls alone would finish the work and still lose the
      // answer — the same "wrote and did not tell you" arm, one layer along.
      for task in batches.values {
        await task.value
      }
    }
    closed = true
    let pending = calls.values.map(\.task)
    for task in pending {
      task.cancel()
    }
    introduction?.cancel()
    diagnosticTask?.cancel()
    await connection.close()
    await diagnosticTask?.value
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
