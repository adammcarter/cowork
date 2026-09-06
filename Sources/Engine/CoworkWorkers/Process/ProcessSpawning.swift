/// Starts a process and streams what it says. The one seam between cowork and
/// the operating system; the launcher's tests stand a fake behind it.
public protocol ProcessSpawning: Sendable {
  /// Starts the process and answers a handle to it. Throws when it cannot be
  /// started at all: no such program, not executable, no such directory.
  func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle
}

/// One running process.
public protocol ProcessHandle: Sendable {
  var pid: Int32 { get }
  /// Output as it arrives and, last, how the process ended. Finishes after
  /// the ending event; nothing follows it.
  var events: AsyncStream<ProcessEvent> { get }
  /// Asks the process to stop, then makes it: TERM, a grace period, then KILL.
  func stop(gracePeriod: Duration) async
}
