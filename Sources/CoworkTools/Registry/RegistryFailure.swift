import CoworkDaemon
import CoworkToolKit
import CoworkTransport

enum RegistryFailure {
  static func result(_ result: RegistryResult) -> ToolResult {
    switch result {
    case .invalidSnapshot: ToolResult(
        message: "cursorInvalid: daemon snapshot is no longer available",
      )
    case .answerTooLarge: ToolResult(failure: "fault", message: "answerTooLarge")
    case let .malformed(reason): ToolResult(message: reason)
    case let .refused(.storage(failure)): ToolResult(
        failure: "fault",
        message: String(describing: failure),
      )
    case let .refused(failure): ToolResult(message: String(describing: failure))
    case let .conversationRefused(.storage(failure)): ToolResult(
        failure: "fault",
        message: String(describing: failure),
      )
    case let .conversationRefused(.backendChanged(transition, moved)): ToolResult(
        lines: BackendChangeRefusal.lines(transition, moved),
      )
    case let .conversationRefused(failure): ToolResult(message: String(describing: failure))
    default: ToolResult(failure: "fault", message: "Unexpected daemon answer")
    }
  }
}
