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

  /// What a session sets in its own environment, to `sdk`, to have the
  /// workers it launches served through the official MCP SDK.
  public static let builtInServerVariable = "COWORK_WORKER_SERVER"

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#only-an-sdk-session-s-workers-are-served-through-the-sdk
  /// The built-in server's arguments for workers a session launches: `worker`,
  /// or `worker --sdk` when the session's stated environment asks for the SDK.
  public static func builtInArguments(statedBy environment: [String: String]) -> [String] {
    environment[builtInServerVariable] == "sdk" ? ["worker", "--sdk"] : ["worker"]
  }
  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#only-an-sdk-session-s-workers-are-served-through-the-sdk
}
