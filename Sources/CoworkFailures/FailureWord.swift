// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#failure-word
/// The fixed word a failure says.
///
/// Built only from a string literal, so it cannot be made from input, and
/// decoded only when the text is in cowork's word grammar, so a string cannot
/// ride in on the socket where a word was meant: anything else decodes as
/// `failure.unworded`.
public struct FailureWord: Hashable, Sendable, Codable, CustomStringConvertible {
  /// The longest a word may be.
  public static let longest = 64

  /// The word an error that has no word of its own is said as.
  public static let unworded = FailureWord.fault("failure.unworded")

  /// The word itself.
  public let text: String
  /// Whose it is to fix.
  public let kind: FailureKind

  private init(text: String, kind: FailureKind) {
    self.text = text
    self.kind = kind
  }

  /// A word for a failure that is the caller's to fix.
  public static func refused(_ literal: StaticString) -> FailureWord {
    FailureWord(text: literal.description, kind: .refused)
  }

  /// A word for a failure that is cowork's or the system's.
  public static func fault(_ literal: StaticString) -> FailureWord {
    FailureWord(text: literal.description, kind: .fault)
  }

  /// The same word, said as the other kind: what a wire case restores, since
  /// the word alone travels as its text.
  public func said(as kind: FailureKind) -> FailureWord {
    FailureWord(text: text, kind: kind)
  }

  /// Whether a text is in cowork's word grammar: it starts with a lowercase
  /// letter, then letters, digits, dots, underscores and hyphens, at most
  /// `longest` bytes.
  public static func isWord(_ text: String) -> Bool {
    guard let first = text.unicodeScalars.first, ("a" ... "z").contains(first),
          text.utf8.count <= longest
    else { return false }
    return text.unicodeScalars.allSatisfy { scalar in
      ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar)
        || ("0" ... "9").contains(scalar) || scalar == "." || scalar == "_" || scalar == "-"
    }
  }

  public var description: String {
    text
  }

  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    self = Self.isWord(text) ? FailureWord(text: text, kind: .refused) : .unworded
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(text)
  }
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#failure-word
