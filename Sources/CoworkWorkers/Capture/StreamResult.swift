import CoreFoundation
import Foundation

/// Construction validates a complete final object; arbitrary stdout cannot be a verdict.
struct StreamResult: Sendable {
  let isError: Bool
  let answer: String

  init(isError: Bool, answer: String) {
    self.isError = isError
    self.answer = answer
  }

  init?(_ object: [String: Any]) {
    guard object["type"] as? String == "result",
          object["subtype"] is String,
          let error = object["is_error"] as? NSNumber,
          CFGetTypeID(error) == CFBooleanGetTypeID() else { return nil }
    isError = error.boolValue
    answer = object["result"] as? String
      ?? (object["errors"] as? [Any])?.compactMap { $0 as? String }.joined(separator: "\n")
      ?? ""
  }
}
