import CoworkTransport
import Foundation

/// Baseline ACP v1. Only a response to the outstanding prompt declares a completed turn.
actor ACPSessionDriver: SessionDriving, SessionResultReading {
  nonisolated let processPerTurn = false
  private let cwd: String
  private let servers: [ResolvedToolServer]
  private var first: ConversationFrame
  private var sessionID: String?
  private var requestID = 0
  private var pending = Data()
  private var answer = ""
  private var awaiting = false

  init(task: String, cwd: String, servers: [ResolvedToolServer] = []) {
    first = ConversationFrame(turn: 1, message: task)
    self.cwd = cwd
    self.servers = servers
  }

  static func initialize() throws -> Data {
    try SessionWire.request("initialize", id: 0, params: [
      "protocolVersion": 1,
      "clientCapabilities": [:],
      "clientInfo": [
        "name": "cowork",
        "version": "1",
      ],
    ])
  }

  func receive(_ bytes: Data, current: any ProcessHandle) async throws -> SessionTurnResult? {
    var result: SessionTurnResult?
    for byte in bytes {
      if byte == 10 {
        let line = pending
        pending.removeAll(keepingCapacity: true)
        if let found = try await consume(line, current: current) {
          result = found
        }
      } else {
        guard pending.count < SessionWire.bound else { throw SessionDriverFailure.frameOversized }
        pending.append(byte)
      }
    }
    return result
  }

  func advance(_ frame: ConversationFrame, continuation _: String?, current: any ProcessHandle)
    async throws(InputFailure) -> (any ProcessHandle)?
  {
    guard awaiting, frame.turn == first.turn + 1 else { throw .closed }
    first = frame
    answer = ""
    awaiting = false
    requestID += 1
    do { try await prompt(current) } catch { throw .failed }
    return nil
  }

  func close(_ current: any ProcessHandle) async {
    await (current as? any ProcessInputWriting)?.closeInput()
  }

  private func consume(
    _ line: Data,
    current: any ProcessHandle,
  ) async throws -> SessionTurnResult? {
    guard JSONNesting.isWithinBound(line),
          let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
          object["jsonrpc"] as? String == "2.0" else { throw SessionDriverFailure.invalidFrame }
    if let method = object["method"] as? String {
      try await notification(object, method: method, current: current)
      return nil
    }
    guard SessionWire.integer(object["id"]) == requestID, !awaiting else { return nil }
    guard object["error"] == nil else { throw SessionDriverFailure.remoteError }
    guard let result = object["result"] as? [String: Any] else {
      throw SessionDriverFailure.invalidFrame
    }
    return try await response(result, current: current)
  }

  private func response(_ result: [String: Any], current: any ProcessHandle)
    async throws -> SessionTurnResult?
  {
    switch requestID {
    case 0:
      guard SessionWire.integer(result["protocolVersion"]) == 1 else {
        throw SessionDriverFailure.incompatibleVersion
      }
      requestID = 1
      try await write(SessionWire.request("session/new", id: 1, params: [
        "cwd": cwd,
        "mcpServers": mcpServers,
      ]), current: current)
      return nil
    case 1:
      guard let value = result["sessionId"] as? String, !value.isEmpty,
            value.utf8.count <= 4096 else { throw SessionDriverFailure.invalidSession }
      sessionID = value
      requestID = 2
      try await prompt(current)
      return nil
    default:
      guard let reason = result["stopReason"] as? String,
            [
              "end_turn",
              "max_tokens",
              "max_turn_requests",
              "refusal",
              "cancelled",
            ].contains(reason)
      else { throw SessionDriverFailure.invalidFrame }
      awaiting = true
      return SessionTurnResult(turn: first.turn, succeeded: reason == "end_turn", answer: answer)
    }
  }

  private func notification(_ object: [String: Any], method: String, current: any ProcessHandle)
    async throws
  {
    if let id = object["id"] {
      guard SessionWire.isIdentity(id) else { throw SessionDriverFailure.invalidFrame }
      let response: [String: Any] = method == "session/request_permission"
        ? ["result": ["outcome": ["outcome": "cancelled"]]]
        : ["error": [
          "code": -32601,
          "message": "Client method unsupported",
        ]]
      try await write(
        SessionWire.bytes(response.merging([
          "jsonrpc": "2.0",
          "id": id,
        ]) { _, new in new }),
        current: current,
      )
      return
    }
    guard method == "session/update", requestID >= 2, !awaiting,
          let params = object["params"] as? [String: Any],
          params["sessionId"] as? String == sessionID,
          let update = params["update"] as? [String: Any],
          update["sessionUpdate"] as? String == "agent_message_chunk",
          let content = update["content"] as? [String: Any], content["type"] as? String == "text",
          let text = content["text"] as? String else { return }
    guard answer.utf8.count + text.utf8.count <= SessionWire.bound else {
      throw SessionDriverFailure.frameOversized
    }
    answer += text
  }

  // @use-case:workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#session-new
  /// Each server in ACP's stdio shape: its environment is a list of name and
  /// value pairs, in name order, never a table.
  private var mcpServers: [[String: Any]] {
    servers.map { server in
      [
        "name": server.name,
        "command": server.command,
        "args": server.args,
        "env": server.environment.sorted { $0.key < $1.key }.map { [
          "name": $0.key,
          "value": $0.value,
        ] },
      ]
    }
  }

  // @use-case:end workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#session-new

  private func prompt(_ current: any ProcessHandle) async throws {
    guard let sessionID else { throw SessionDriverFailure.invalidSession }
    try await write(SessionWire.request("session/prompt", id: requestID, params: [
      "sessionId": sessionID,
      "prompt": [[
        "type": "text",
        "text": first.message,
      ]],
    ]), current: current)
  }

  private func write(_ bytes: Data, current: any ProcessHandle) async throws {
    guard let input = current as? any ProcessInputWriting else {
      throw SessionDriverFailure.inputUnavailable
    }
    try await input.writeInput(bytes)
  }
}
