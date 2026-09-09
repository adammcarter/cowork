/// Text and structured content are views of one bounded answer.
public struct ToolResult: Sendable {
  private static let exactFields = [
    "task-display", "task-info", "next", "next-for", "monitor", "monitor-bound", "monitor-session",
  ]
  public let value: JSON
  public init(fields: JSON) {
    self.init(fields: fields, payloadKey: nil, payload: nil)
  }

  package init(fields: JSON, payloadKey: String?, payload: String?) {
    var bounded = Excerpt.bound(fields)
    if fields["contract-version"] == "cowork-next/2", var object = bounded.object {
      for key in Self.exactFields {
        if let value = fields.object?[key] {
          object[key] = value
        }
      }
      bounded = .object(object)
    }
    if let payloadKey, let payload, var object = bounded.object {
      object[payloadKey] = .string(payload)
      if payloadKey == "bytes" {
        object["content"] = .string(payload)
      }
      bounded = .object(object)
    }
    let candidate: JSON = [
      "content": [["type": "text", "text": .string(Self.text(bounded))]],
      "structuredContent": bounded,
      "isError": false,
    ]
    if let size = try? candidate.bytes().count, size <= 4 * 1024 * 1024 - 1024 {
      value = candidate
    } else {
      value = ToolResult(failure: "fault", message: "answerTooLarge").value
    }
  }

  public init(failure kind: String = "refused", message: String) {
    value = [
      "content": [["type": "text", "text": .string("\(kind): \(Excerpt.of(message))")]],
      "isError": true,
    ]
  }

  private static func text(_ value: JSON) -> String {
    switch value {
    case let .object(fields): fields.keys.sorted().map { "\($0): \(text(fields[$0] ?? .null))" }
      .joined(separator: "\n")
    case let .array(items): items.map(text).joined(separator: "\n\n")
    case let .string(word): escaped(word)
    case let .integer(count): String(count)
    case let .number(count): String(count)
    case let .bool(flag): String(flag)
    case .null: "null"
    }
  }

  private static func escaped(_ text: String) -> String {
    text.unicodeScalars.map { scalar in
      switch scalar.value {
      case 10: "\\n"
      case 13: "\\r"
      case 9: "\\t"
      case 0 ..< 32, 127 ... 159, 0x2028, 0x2029:
        "\\u{" + String(scalar.value, radix: 16) + "}"
      default: String(scalar)
      }
    }.joined()
  }
}
