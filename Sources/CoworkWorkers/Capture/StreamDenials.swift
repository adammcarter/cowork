import Foundation

//: @use-case:workers.capture.a_reported_denial_becomes_a_worker_message#classifier
/// Reads the two shipped stream grammars for denials the worker reported.
///
/// Claude's stream-json says it twice: a tool result carrying `is_error` and
/// permission-rule metadata arrives while the run is live, and the closing `result`
/// message repeats every refused call in `permission_denials`. Both are read,
/// correlated on the tool-use id, and recorded once — the live one so a monitor
/// sees the block as it happens, the closing one so a denial with no text is
/// still counted.
///
/// Codex reports declined command_execution items. Its rejection path also
/// carries setup errors, so the backend reason must name an actual refusal.
/// A failed item's output is only command output, never permission evidence.
///
/// Nothing here reads an exit status.
struct StreamDenials: Sendable {
  private var tools: [String: String] = [:]
  private var reasons: [String: String] = [:]
  private var keys: Set<String> = []
  private(set) var found: [StreamDenial] = []

  mutating func consume(_ object: [String: Any]) {
    switch object["type"] as? String {
    case "assistant": remember(object)
    case "user": readToolResults(object)
    case "result": readPermissionDenials(object)
    case "item.completed", "item.updated": readItem(object["item"] as? [String: Any])
    default: break
    }
  }

  /// Drains what has not been reported yet, so a caller polling the capture
  /// never publishes the same denial twice.
  mutating func take() -> [StreamDenial] {
    defer { found.removeAll(keepingCapacity: true) }
    return found
  }

  // MARK: - Claude stream-json

  /// A tool_use block names the tool the later result belongs to. Without this
  /// the refusal text arrives attached to an id and nothing else.
  private mutating func remember(_ object: [String: Any]) {
    for block in blocks(of: object) where block["type"] as? String == "tool_use" {
      guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
      tools[id] = name
    }
  }

  private mutating func readToolResults(_ object: [String: Any]) {
    let flagged = permissionFlagged(object)
    for block in blocks(of: object) where block["type"] as? String == "tool_result" {
      guard truthy(block["is_error"]) else { continue }
      let id = block["tool_use_id"] as? String
      let reason = text(block["content"])
      if let id {
        reasons[id] = reason
      }
      guard let id, flagged.contains(id) else { continue }
      record(StreamDenial(tool: tools[id] ?? id, reason: reason, key: id))
    }
  }

  /// The frame's own word for why a tool did not run. `permission-rule` is what
  /// a denied call is tagged with; anything else is left alone.
  private func permissionFlagged(_ object: [String: Any]) -> Set<String> {
    var flagged: Set<String> = []
    for entry in object["tool_result_meta"] as? [[String: Any]] ?? [] {
      guard let id = entry["id"] as? String,
            entry["non_execution_kind"] as? String == "permission-rule" else { continue }
      flagged.insert(id)
    }
    return flagged
  }

  private mutating func readPermissionDenials(_ object: [String: Any]) {
    for entry in object["permission_denials"] as? [[String: Any]] ?? [] {
      let id = entry["tool_use_id"] as? String
      let tool = entry["tool_name"] as? String ?? tools[id ?? ""] ?? ""
      record(StreamDenial(tool: tool, reason: reasons[id ?? ""] ?? "", key: id))
    }
  }

  // MARK: - Codex items

  private mutating func readItem(_ item: [String: Any]?) {
    guard let item,
          item["type"] as? String == "command_execution",
          item["status"] as? String == "declined",
          let reason = item["aggregated_output"] as? String,
          DenialVocabulary.namesCodexRefusal(reason) else { return }
    let tool = item["command"] as? String ?? ""
    record(StreamDenial(tool: tool, reason: reason, key: item["id"] as? String))
  }

  // MARK: - Shared

  private mutating func record(_ denial: StreamDenial) {
    guard keys.insert(denial.key).inserted else { return }
    found.append(denial)
  }

  private func blocks(of object: [String: Any]) -> [[String: Any]] {
    (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
  }

  /// Content is a string in the shapes captured, and an array of blocks in
  /// others; a shape neither of those says nothing rather than being coerced.
  private func text(_ value: Any?) -> String {
    if let string = value as? String {
      return string
    }
    guard let blocks = value as? [[String: Any]] else { return "" }
    return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
  }

  private func truthy(_ value: Any?) -> Bool {
    (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
  }
}

//: @use-case:end workers.capture.a_reported_denial_becomes_a_worker_message#classifier
