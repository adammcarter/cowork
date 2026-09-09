/// The environment a worker starts with. A closed set, built up from nothing:
/// the worker never inherits cowork's own shell.
public struct WorkerEnvironment: Equatable, Sendable {
  /// Only values actually resolved for this launch, including overwritten provider credentials.
  public let resolvedSecrets: Set<String>
  public private(set) var variables: [String: String]

  /// The base every worker gets: a path to the system's tools and nothing else.
  public static let base: [String: String] = [
    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
  ]

  public init(_ variables: [String: String] = base, resolvedSecrets: Set<String> = []) {
    self.resolvedSecrets = resolvedSecrets
    self.variables = variables
  }

  public subscript(name: String) -> String? {
    variables[name]
  }
}
