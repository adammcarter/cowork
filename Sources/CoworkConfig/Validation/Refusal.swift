/// One thing wrong with a document, named so a person can fix it.
///
/// Every case carries the dotted path of what it is about, and `message` says
/// it in one sentence. Validation collects every refusal rather than stopping at
/// the first, so one run shows the whole picture.
public enum Refusal: Equatable, Sendable {
  case unsupported(at: String)
  case missingSchemaVersion
  case unsupportedSchemaVersion(Int)
  case unknownTable(String)
  case unknownKey(at: String)
  case missingKey(at: String)
  case wrongType(at: String, wanted: ValueType, found: String)
  case notOneOf(at: String, found: String, allowed: [String])
  case notARelativePath(at: String, found: String)
  /// An executable is a pathname, decided once. A bare name would be resolved
  /// by a search path cowork does not own, and a relative one by whatever
  /// directory the worker happens to start in — either of which lets something
  /// other than the row choose which program runs.
  case notAnAbsolutePath(at: String, found: String)
  case notAStandingFileTemplate(at: String)
  case notAURL(at: String, found: String)
  case notACredentialReference(at: String, length: Int)
  case unknownIdentifier(at: String, found: String, in: String)
  /// A declared list must contain at least one nonempty value.
  case emptyListOrElement(at: String)
  /// A declared list repeats a value.
  case duplicateElements(at: String)
  // Rules the shape cannot see, found when a checked document is loaded.
  /// A list that must carry a token does not: `model_args` without `{model}`.
  case tokenMissing(at: String, token: String)
  /// `task_delivery = "argv"` but `{task}` is not one whole element of `args`.
  case taskNotAWholeArgument(at: String)
  /// A key that only makes sense beside another: `resume_args` needs
  /// `continuation_field`, `mcp_file` needs `mcp_file_format`.
  case requires(at: String, other: String)
  /// Two keys that cannot both be set: `mcp_file` and `mcp_args`.
  case conflicts(at: String, with: String)
  /// A count or duration that must be positive is not.
  case notPositive(at: String, found: Int)
  /// A byte ceiling may be zero, but never negative.
  case negativeBound(at: String, found: Int)
  /// An environment entry that would change how the program itself runs.
  case protectedVariable(at: String)
  /// An environment key must be a bare ASCII upper-snake identifier.
  case invalidEnvironmentVariable(at: String)
  /// A credential reference cannot select a process-control variable either.
  case protectedCredential(at: String, variable: String)
  /// Configuration env tables hold ordinary literals, never inline secrets.
  case literalSecret(at: String)
  /// A choice cowork will not make on the author's behalf: it must be written
  /// down, and no value is invented for a document that leaves it out.
  case mustDeclare(at: String, allowed: [String])
  /// A string that must hold one JSON object does not.
  case notAJSONObject(at: String)

  /// The dotted path this refusal is about; empty for the file as a whole.
  public var path: String {
    switch self {
    case .missingSchemaVersion, .unsupportedSchemaVersion: ""
    case let .unsupported(at: path): path
    case let .unknownTable(name): name
    case let .unknownKey(at: path), let .missingKey(at: path): path
    case let .emptyListOrElement(at: path), let .duplicateElements(at: path): path
    case let .wrongType(at: path, _, _), let .notOneOf(at: path, _, _),
         let .notARelativePath(at: path, _), let .notAnAbsolutePath(at: path, _),
         let .notAStandingFileTemplate(at: path),
         let .notAURL(at: path, _),
         let .notACredentialReference(at: path, _), let .unknownIdentifier(at: path, _, _),
         let .tokenMissing(at: path, _), let .taskNotAWholeArgument(at: path),
         let .requires(at: path, _), let .conflicts(at: path, _), let .notPositive(at: path, _),
         let .negativeBound(at: path, _),
         let .protectedVariable(at: path), let .protectedCredential(at: path, _),
         let .literalSecret(at: path), let .invalidEnvironmentVariable(at: path),
         let .mustDeclare(at: path, _), let .notAJSONObject(at: path):
      path
    }
  }

  public var message: String {
    switch self {
    case let .unsupported(at: path):
      "`\(path)` is recognised but unsupported by this build."
    case .missingSchemaVersion:
      "The first line must be `schema = <version>`; this file has none."
    case let .unsupportedSchemaVersion(version):
      "This file says `schema = \(version)`, a version this cowork does not know."
    case let .unknownTable(name):
      "`[\(name)]` is not a table cowork knows."
    case let .unknownKey(at: path):
      "`\(path)` is not a key the configuration schema knows."
    case let .missingKey(at: path):
      "`\(path)` is required and missing."
    case let .emptyListOrElement(at: path):
      "`\(path)` must not be empty or contain an empty string."
    case let .duplicateElements(at: path):
      "`\(path)` must not contain duplicate strings."
    case let .wrongType(at: path, wanted, found):
      "`\(path)` must be \(wanted.described); it is \(found)."
    case let .notOneOf(at: path, found, allowed):
      "`\(path)` must be one of \(allowed.map { "`\($0)`" }.joined(separator: ", ")); "
        + "it is `\(found)`."
    case let .notARelativePath(at: path, found):
      "`\(path)` must be a relative path of exactly one directory and one file, like "
        + "`.grok/config.toml`; it is `\(found)`."
    case let .notAnAbsolutePath(at: path, found):
      "`\(path)` must be an absolute pathname, or a `~/` one this account can expand; "
        + "a bare name has no reviewed search path and a relative one has no stable base. "
        + "It is `\(found)`."
    case let .notAStandingFileTemplate(at: path):
      "`\(path)` must be {workspace}/ followed by a relative path without empty, . or .. segments."
    case let .notAURL(at: path, found):
      "`\(path)` must be an http or https URL with a host; it is `\(found)`."
    case let .notACredentialReference(at: path, length):
      "`\(path)` must name where a secret lives, like `env:MY_API_KEY`, never the secret; "
        + "the rejected value has \(length) characters."
    case let .unknownIdentifier(at: path, found, table):
      "`\(path)` names `\(found)`, which is not declared under `[\(table)]`."
    case let .tokenMissing(at: path, token):
      "`\(path)` must carry `\(token)` somewhere in it; it does not."
    case let .taskNotAWholeArgument(at: path):
      "`\(path)` must hold `{task}` as one whole element when task_delivery is argv."
    case let .requires(at: path, other):
      "`\(path)` needs `\(other)` beside it."
    case let .conflicts(at: path, with):
      "`\(path)` cannot be set together with `\(with)`."
    case let .negativeBound(at: path, found):
      "`\(path)` must be zero or greater; it is \(found)."
    case let .notPositive(at: path, found):
      "`\(path)` must be greater than zero; it is \(found)."
    case let .protectedCredential(at: path, variable):
      "`\(path)` names protected variable `\(variable)`, which cowork refuses to set."
    case let .literalSecret(at: path):
      "`\(path)` looks like a credential; use a reference instead."
    case let .invalidEnvironmentVariable(at: path):
      "`\(path)` must name an environment variable matching [A-Z_][A-Z0-9_]*."
    case let .protectedVariable(at: path):
      "`\(path)` would change how the program itself runs, and cowork refuses to set it."
    case let .notAJSONObject(at: path):
      "`\(path)` must hold one JSON object, like `{\"key\": \"value\"}`; it does not."
    case let .mustDeclare(at: path, allowed):
      "`\(path)` must be declared, one of "
        + allowed.map { "`\($0)`" }.joined(separator: ", ")
        + "; cowork will not choose one for you."
    }
  }
}
