/// How the resolved servers reach the worker: extra arguments, and a file the
/// launcher must write first, when the row reads its servers from disk.
public struct ToolServerHandover: Equatable, Sendable {
  public let servers: [ResolvedToolServer]
  /// Arguments appended to the invocation, in order.
  public let arguments: [String]
  /// A file to write before launch: its path relative to the workspace, and
  /// its contents. Nil for a row that takes its servers by flag.
  public let file: File?
  /// Variables added to the worker's environment, last, when the row reads its
  /// servers from one. Empty for every other row.
  public let environment: [String: String]

  public struct File: Equatable, Sendable {
    public let relativePath: String
    public let contents: String
  }

  public init(
    servers: [ResolvedToolServer],
    arguments: [String],
    file: File? = nil,
    environment: [String: String] = [:],
  ) {
    self.servers = servers
    self.arguments = arguments
    self.file = file
    self.environment = environment
  }

  public static let none = ToolServerHandover(servers: [], arguments: [])

  /// Whether the worker is handed cowork's own server, and so can reach its
  /// parent with ask_parent, tell_parent and finish.
  public var talksBack: Bool {
    servers.first?.name == ResolvedToolServer.builtInName
  }
}
