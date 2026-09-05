/// One thing wrong with a document, named so a person can fix it.
///
/// Every case carries the dotted path of what it is about, and `message` says
/// it in one sentence. Validation collects every refusal rather than stopping at
/// the first, so one run shows the whole picture.
public enum Refusal: Equatable, Sendable {
  case missingSchemaVersion
  case unsupportedSchemaVersion(Int)
  case unknownTable(String)
  case unknownKey(at: String)
  case missingKey(at: String)
  case wrongType(at: String, wanted: ValueType, found: String)
  case notOneOf(at: String, found: String, allowed: [String])
  case notARelativePath(at: String, found: String)
  case notAURL(at: String, found: String)
  case notACredentialReference(at: String, found: String)
  case unknownIdentifier(at: String, found: String, in: String)

  /// The dotted path this refusal is about; empty for the file as a whole.
  public var path: String {
    switch self {
    case .missingSchemaVersion, .unsupportedSchemaVersion: ""
    case let .unknownTable(name): name
    case let .unknownKey(at: path), let .missingKey(at: path): path
    case let .wrongType(at: path, _, _), let .notOneOf(at: path, _, _),
         let .notARelativePath(at: path, _), let .notAURL(at: path, _),
         let .notACredentialReference(at: path, _), let .unknownIdentifier(at: path, _, _):
      path
    }
  }

  public var message: String {
    switch self {
    case .missingSchemaVersion:
      "The first line must be `schema = <version>`; this file has none."
    case let .unsupportedSchemaVersion(version):
      "This file says `schema = \(version)`, a version this cowork does not know."
    case let .unknownTable(name):
      "`[\(name)]` is not a table cowork knows."
    case let .unknownKey(at: path):
      "`\(path)` is not a key cowork knows."
    case let .missingKey(at: path):
      "`\(path)` is required and missing."
    case let .wrongType(at: path, wanted, found):
      "`\(path)` must be \(wanted.described); it is \(found)."
    case let .notOneOf(at: path, found, allowed):
      "`\(path)` must be one of \(allowed.map { "`\($0)`" }.joined(separator: ", ")); "
        + "it is `\(found)`."
    case let .notARelativePath(at: path, found):
      "`\(path)` must be a relative path of exactly one directory and one file, like "
        + "`.grok/config.toml`; it is `\(found)`."
    case let .notAURL(at: path, found):
      "`\(path)` must be an http or https URL with a host; it is `\(found)`."
    case let .notACredentialReference(at: path, found):
      "`\(path)` must name where a secret lives, like `env:MY_API_KEY`, never the secret; "
        + "it is `\(found)`."
    case let .unknownIdentifier(at: path, found, table):
      "`\(path)` names `\(found)`, which is not declared under `[\(table)]`."
    }
  }
}
