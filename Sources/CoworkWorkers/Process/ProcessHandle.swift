import CoworkContract
import CoworkRecords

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
  /// Whether the worker read every byte of the launch's stdin task.
  ///
  /// Decided by what was left unread when cowork let go of stdin: bytes that
  /// never left cowork and bytes still sitting in the pipe both count, so a
  /// task's size and the order of exit and write decide nothing. It is asked
  /// only after the ending event, by which time stdin has been closed and the
  /// count taken.
  func taskWasTaken() async -> Bool
  /// Looks for processes of this dispatch that outlived the group signal, and
  /// says what can be claimed. Called once per ending, after the group has been
  /// signalled and before settlement is written.
  func contained(for id: DispatchID) async -> Containment
  /// How each output channel stopped, per channel. Asked once, after the
  /// ending event and before the output is sealed.
  func streamEndings() async -> [WorkerStream: StreamEnding]
}

public extension ProcessHandle {
  /// A handle with no stdin of its own delivered the whole of nothing.
  func taskWasTaken() async -> Bool {
    true
  }

  /// A handle with no real process group behind it has nothing to survey, and
  /// must never borrow `clean` from the fact that it looked at nothing.
  func contained(for _: DispatchID) async -> Containment {
    .unchecked
  }

  /// A handle with no pipes of its own saw nothing stop, and says nothing.
  func streamEndings() async -> [WorkerStream: StreamEnding] {
    [:]
  }
}
