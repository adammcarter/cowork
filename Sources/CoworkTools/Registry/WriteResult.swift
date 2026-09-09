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
    if case let .unavailable(message) = result {
      return ToolResult(message: message)
    }
    return RegistryFailure.result(result)
  }
}
