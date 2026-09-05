/// What a value may be. Validation turns each into a refusal by name when the
/// file disagrees; the document turns each into a word a reader understands.
public indirect enum ValueType: Equatable, Sendable {
  case string
  case integer
  case boolean
  /// A filesystem path; `~` means home and nothing else is expanded.
  case path
  /// A path with no leading slash, exactly `<dir>/<file>`.
  case relativePath
  /// An http or https URL with a host.
  case url
  case stringList
  /// A table whose keys the user chooses and whose values are all of one type,
  /// such as an environment: `table(of: .string)`.
  case table(of: ValueType)
  /// One of a closed set of spellings.
  case oneOf([String])
  /// `env:NAME` — a reference to where a secret lives, never the secret.
  case credentialReference
  /// Ids declared under a keyed table: `providers = ["nvidia", "omlx"]`.
  case identifiers(in: String)

  /// The words a refusal uses: "an integer", "a list of strings".
  public var described: String {
    switch self {
    case .string: "a string"
    case .integer: "an integer"
    case .boolean: "a boolean"
    case .path: "a path"
    case .relativePath: "a relative path"
    case .url: "a URL"
    case .stringList: "a list of strings"
    case let .table(of: inner): "a table of \(inner.describedPlural)"
    case let .oneOf(values): "one of \(values.joined(separator: ", "))"
    case .credentialReference: "a credential reference"
    case let .identifiers(in: table): "a list of ids declared under [\(table)]"
    }
  }

  private var describedPlural: String {
    switch self {
    case .string: "strings"
    case .integer: "integers"
    case .boolean: "booleans"
    case .stringList: "lists of strings"
    default: described.replacingOccurrences(of: "a ", with: "")
    }
  }
}
