/// A server as the worker will get it: the declaration with tokens filled and
/// the dispatch's overrides applied.
public struct ResolvedToolServer: Equatable, Sendable {
  public let name: String
  public let command: String
  public let args: [String]
  public let environment: [String: String]

  public init(
    name: String,
    command: String,
    args: [String] = [],
    environment: [String: String] = [:],
  ) {
    self.name = name
    self.command = command
    self.args = args
    self.environment = environment
  }

  /// The server cowork itself provides to every capable worker: this binary in
  /// `worker` mode, speaking for the one dispatch its environment names.
  public static let builtInName = "worker"
}
