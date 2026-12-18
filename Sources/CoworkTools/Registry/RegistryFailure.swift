import CoworkDaemon
import CoworkFailures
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
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#legacy-refusal-said
    case let .refused(failure): ToolResult(said: failure.said)
    case let .conversationRefused(.backendChanged(transition, moved)): ToolResult(
        lines: BackendChangeRefusal.lines(transition, moved),
      )
    case let .conversationRefused(failure): ToolResult(said: failure.said)
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#legacy-refusal-said
    default: ToolResult(failure: "fault", message: "Unexpected daemon answer")
    }
  }
}
