/// Why a launch could not start. Each is one of the pure pieces\' refusals or
/// the spawner\'s, carried whole so the caller sees the same words a row-level
/// check would give.
public enum LaunchRefusal: Error, Equatable, Sendable {
  case invocation(InvocationRefusal)
  case environment(EnvironmentRefusal)
  case toolServers(ToolServerRefusal)
  case spawn(SpawnFailure)
  /// A file the launch had to write could not be written.
  case unwritable(path: String, reason: String)
  case noSuchRow(String)
  case invalidChoice(String)
}
