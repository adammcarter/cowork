// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#said-failure
/// What crosses for a failure: whose it is, its word, and the id it is about.
///
/// It has no field that can hold text. The word is a `FailureWord` and the id
/// decodes only in cowork's id grammar, so nothing a failure knows can ride
/// out on it.
public struct SaidFailure: Hashable, Sendable, Codable {
  private enum CodingKeys: String, CodingKey {
    case kind
    case word
    case id
  }

  public let word: FailureWord
  /// The dispatch or task the failure is about.
  public let id: String?

  public init(word: FailureWord, id: String?) {
    self.word = word
    self.id = id
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(FailureKind.self, forKey: .kind)
    word = try container.decode(FailureWord.self, forKey: .word).said(as: kind)
    id = try container.decodeIfPresent(String.self, forKey: .id).flatMap(Self.id)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(word.kind, forKey: .kind)
    try container.encode(word, forKey: .word)
    try container.encodeIfPresent(id, forKey: .id)
  }

  /// An id by cowork's grammar — a dispatch id or a task id: letters, digits,
  /// hyphen and underscore, at most 128 of them — or nothing.
  static func id(_ text: String) -> String? {
    guard (1 ... 128).contains(text.utf8.count) else { return nil }
    let allowed = text.unicodeScalars.allSatisfy { scalar in
      ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar)
        || ("0" ... "9").contains(scalar) || scalar == "_" || scalar == "-"
    }
    return allowed ? text : nil
  }
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#said-failure
