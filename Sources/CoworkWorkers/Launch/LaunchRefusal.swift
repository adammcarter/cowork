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
  /// Refused for what was chosen, in the words of the choice's own family.
  case choice(ChoiceRefusal)
  /// The file at the row's executable is not the one the snapshot admitted.
  case executableReplaced(String)
}

public extension LaunchRefusal {
  /// The one line the dispatch's ending carries: the refusal's word, then its
  /// detail, in the vocabulary a caller branches on rather than in Swift's
  /// spelling of an enum case.
  var settlementReason: String {
    detail.map { "\(word.text): \($0)" } ?? word.text
  }
}
