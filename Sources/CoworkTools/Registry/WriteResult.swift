import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum WriteResult {
  static func refusal(_ result: RegistryResult) -> ToolResult {
    switch result {
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#daemon-answer
    case let .failed(said): ToolResult(said: said)
    case let .backendChanged(transition, moved): ToolResult(
        failure: ConversationFailure.backendChanged(transition, moved).word,
        lines: BackendChangeRefusal.lines(transition, moved),
      )
    default: ToolResult(said: SessionFailure.unexpectedAnswer.said)
      // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#daemon-answer
    }
  }
}
