import CoworkConfig
import Foundation

enum ProviderResponse {
  static func output(
    _ bytes: Data,
    kind: ProviderKind,
    redaction: BackendRedaction,
  ) throws -> Data {
    guard let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
          object["error"] == nil else { throw BackendFailure.malformedBody }
    let text: String
    if kind == .anthropic {
      guard let content = object["content"] as? [[String: Any]], !content.isEmpty,
            content.allSatisfy({ $0["type"] as? String == "text" && $0["text"] is String })
      else { throw BackendFailure.malformedBody }
      text = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
    } else {
      guard let choices = object["choices"] as? [[String: Any]], choices.count == 1,
            let message = choices[0]["message"] as? [String: Any],
            let content = message["content"] as? String else { throw BackendFailure.malformedBody }
      text = content
    }
    return Data(redaction.text(text).utf8)
  }
}
