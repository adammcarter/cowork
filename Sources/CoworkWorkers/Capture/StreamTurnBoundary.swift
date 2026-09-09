import CoworkConfig
import Foundation

/// Only completed protocol results are boundaries; requests and notifications are not.
enum StreamTurnBoundary {
  static func matches(_ object: [String: Any], protocolName: SessionProtocol) -> Bool {
    switch protocolName {
    case .streamJSON:
      return StreamResult(object) != nil
        || object["type"] as? String == "turn.completed"
        || object["type"] as? String == "turn.failed"
    case .mcp:
      guard object["jsonrpc"] as? String == "2.0", object["id"] != nil,
            let result = object["result"] as? [String: Any] else { return false }
      return result["content"] is [[String: Any]]
    case .acp:
      guard object["jsonrpc"] as? String == "2.0", object["id"] != nil,
            let result = object["result"] as? [String: Any],
            let reason = result["stopReason"] as? String else { return false }
      return ["end_turn", "max_tokens", "max_turn_requests", "refusal", "cancelled"]
        .contains(reason)
    }
  }
}
