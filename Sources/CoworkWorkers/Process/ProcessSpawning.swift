/// Starts a process and streams what it says. The one seam between cowork and
/// the operating system; the launcher's tests stand a fake behind it.
public protocol ProcessSpawning: Sendable {
  /// Starts the process and answers a handle to it. Throws when it cannot be
  /// started at all: no such program, not executable, no such directory.
  func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle
}
