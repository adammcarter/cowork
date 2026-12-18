import CoworkDaemon
import CoworkToolKit
import CoworkTransport

enum WriteResult {
  static func failure(_ result: RegistryResult) -> ToolFailure {
    let rendered = refusal(result).value["content"][0]["text"].string
      ?? "fault: Unexpected daemon answer"
    if rendered.hasPrefix("fault: ") {
      return ToolFailure(kind: "fault", message: String(rendered.dropFirst(7)))
    }
    return ToolFailure(message: rendered.hasPrefix("refused: ")
      ? String(rendered.dropFirst(9)) : rendered)
  }

  static func refusal(_ result: RegistryResult) -> ToolResult {
    switch result {
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#daemon-answer
    case let .failed(said): ToolResult(said: said)
    case let .backendChanged(transition, moved): ToolResult(
        lines: BackendChangeRefusal.lines(transition, moved),
      )
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#daemon-answer
    case let .unavailable(message): ToolResult(message: message)
    default: RegistryFailure.result(result)
    }
  }
}
