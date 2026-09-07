/// What each value type refuses. One small check per case; the shapes that carry
/// a grammar — relative paths, URLs, credential references — spell it out.
extension ValueType {
  /// The refusals `value` earns against this type. `declared` answers which ids
  /// exist under a keyed table, for `identifiers(in:)`.
  func refusals(
    for value: ConfigValue, at path: String, declared: (String) -> Set<String>,
  ) -> [Refusal] {
    switch self {
    case .string, .path, .oneOf, .relativePath, .url, .credentialReference:
      guard let text = value.string else { return [wrong(at: path, value.described)] }
      return textRefusals(for: text, at: path)
    case .integer:
      return value.integer == nil ? [wrong(at: path, value.described)] : []
    case .boolean:
      return value.isBoolean ? [] : [wrong(at: path, value.described)]
    case .stringList:
      return Self.strings(of: value) == nil ? [wrong(at: path, Self.describeArray(value))] : []
    case let .table(of: inner):
      return tableRefusals(for: value, of: inner, at: path)
    case let .identifiers(in: table):
      guard let ids = Self.strings(of: value) else {
        return [wrong(at: path, Self.describeArray(value))]
      }
      let known = declared(table)
      return ids.filter { !known.contains($0) }.map { .unknownIdentifier(
        at: path,
        found: $0,
        in: table,
      ) }
    }
  }

  /// The types that take a string and then judge its spelling.
  private func textRefusals(for text: String, at path: String) -> [Refusal] {
    switch self {
    case let .oneOf(allowed) where !allowed.contains(text):
      [.notOneOf(at: path, found: text, allowed: allowed)]
    case .relativePath where !Self.isRelativePath(text):
      [.notARelativePath(at: path, found: text)]
    case .url where !Self.isURL(text):
      [.notAURL(at: path, found: text)]
    case .credentialReference where !Self.isCredentialReference(text):
      [.notACredentialReference(at: path, length: text.count)]
    default:
      []
    }
  }

  /// A table whose values must all be of one type.
  private func tableRefusals(
    for value: ConfigValue,
    of inner: ValueType,
    at path: String,
  ) -> [Refusal] {
    guard let entries = value.table else { return [wrong(at: path, value.described)] }
    let odd = entries.sorted(by: { $0.key < $1.key })
      .first { !inner.refusals(for: $0.value, at: path) { _ in [] }.isEmpty }
    guard let odd else { return [] }
    return [wrong(at: path, "a table holding \(odd.value.described)")]
  }

  private func wrong(at path: String, _ found: String) -> Refusal {
    .wrongType(at: path, wanted: self, found: found)
  }

  private static func strings(of value: ConfigValue) -> [String]? {
    guard let items = value.array else { return nil }
    let strings = items.compactMap(\.string)
    return strings.count == items.count ? strings : nil
  }

  private static func describeArray(_ value: ConfigValue) -> String {
    guard let items = value.array, let odd = items.first(where: { $0.string == nil }) else {
      return value.described
    }
    return "an array holding \(odd.described)"
  }

  /// Exactly `<dir>/<file>`: two non-empty segments, neither `.` nor `..`, no
  /// leading slash.
  private static func isRelativePath(_ text: String) -> Bool {
    let parts = text.split(separator: "/", omittingEmptySubsequences: false)
    return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
  }

  /// `http://` or `https://` followed by a host.
  private static func isURL(_ text: String) -> Bool {
    for scheme in ["http://", "https://"] where text.hasPrefix(scheme) {
      return !text.dropFirst(scheme.count).prefix { $0 != "/" }.isEmpty
    }
    return false
  }

  /// `env:` followed by an upper snake case variable name.
  private static func isCredentialReference(_ text: String) -> Bool {
    guard text.hasPrefix("env:") else { return false }
    let name = text.dropFirst(4)
    guard let first = name.first, first.isLetter || first == "_" else { return false }
    return name.allSatisfy { ($0.isUppercase && $0.isLetter) || $0.isNumber || $0 == "_" }
  }
}
