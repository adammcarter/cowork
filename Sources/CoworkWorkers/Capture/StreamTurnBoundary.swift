import CoworkConfig
import Foundation

/// Only completed protocol results are boundaries; requests and notifications are not.
enum StreamTurnBoundary {
  static func matches(_ object: [String: Any], protocolName: SessionProtocol) -> Bool {
    switch protocolName {
    case .streamJSON:
      StreamResult(object) != nil
        || object["type"] as? String == "turn.completed"
        || object["type"] as? String == "turn.failed"
    case .mcp, .acp:
      // A driver must negotiate and correlate its own completion response.
      false
    }
  }
}
