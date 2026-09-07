/// One running process.
public protocol ProcessHandle: Sendable {
  var pid: Int32 { get }
  /// Output as it arrives and, last, how the process ended. Finishes after
  /// the ending event; nothing follows it. Output has a 250 ms drain allowance
  /// after the leader exits, even when descendants keep the pipes open.
  var events: AsyncStream<ProcessEvent> { get }
  /// Stops the whole process group: TERM, a grace period, then KILL, including
  /// descendants that outlive the leader.
  func stop(gracePeriod: Duration) async
}
