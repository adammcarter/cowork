/// What a value may be. The parser turns each into a refusal by name when the
/// file disagrees; the document turns each into a word a reader understands.
public enum ValueType: Equatable, Sendable {
  case string
  case integer
  case boolean
  /// A filesystem path; `~` means home and nothing else is expanded.
  case path
  /// A path with no leading slash, exactly `<dir>/<file>`.
  case relativePath
  case url
  case stringList
  /// A table of string → string, such as an environment.
  case stringTable
  /// One of a closed set of spellings.
  case oneOf([String])
  /// `env:NAME` — a reference to where a secret lives, never the secret.
  case credentialReference
  /// Ids declared under a keyed table: `providers = ["nvidia", "omlx"]`.
  case identifiers(in: String)
}
