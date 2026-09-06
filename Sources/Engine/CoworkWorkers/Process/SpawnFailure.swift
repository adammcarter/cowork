/// Why a process could not be started at all.
public enum SpawnFailure: Error, Equatable, Sendable {
  case noSuchExecutable(String)
  case noSuchDirectory(String)
  /// The system's own words, when it is something else.
  case failed(String)
}
