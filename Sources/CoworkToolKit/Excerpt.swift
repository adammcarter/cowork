package enum Excerpt {
  package static func of(_ text: String) -> String {
    guard text.utf8.count > 256 else { return text }
    let marker = "…[truncated]"
    var room = 256 - marker.utf8.count
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      guard scalar.utf8.count <= room else { break }
      result.append(scalar)
      room -= scalar.utf8.count
    }
    return String(result) + marker
  }

  package static func bound(_ value: JSON) -> JSON {
    switch value {
    case let .string(text): .string(of(text))
    case let .array(items): .array(items.map(bound))
    case let .object(fields): .object(fields.mapValues(bound))
    default: value
    }
  }
}
