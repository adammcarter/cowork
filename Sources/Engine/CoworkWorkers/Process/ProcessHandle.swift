/// One running process.
public protocol ProcessHandle: Sendable {
  var pid: Int32 { get }
  /// Output as it arrives and, last, how the process ended. Finishes after
  /// the ending event; nothing follows it.
  var events: AsyncStream<ProcessEvent> { get }
  /// Asks the process to stop, then makes it: TERM, a grace period, then KILL.
  func stop(gracePeriod: Duration) async
}
