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
  /// Whether every byte of the launch's stdin task left cowork's hands.
  ///
  /// A fact about the HAND-OVER and never about a worker having held the brief:
  /// a task small enough for the pipe buffer is delivered whole even when
  /// nothing reads it, and nothing here can see the other end of a buffer. It
  /// is asked only after the ending event, by which time the feeding task has
  /// been joined.
  func taskWasTaken() async -> Bool
  /// Looks for processes of this dispatch that outlived the group signal, and
  /// says what can be claimed. Called once per ending, after the group has been
  /// signalled and before settlement is written.
  func contained(for id: DispatchID) async -> Containment
  /// How each output channel stopped, per channel. Asked once, after the
  /// ending event and before the output is sealed.
  func streamEndings() async -> [WorkerStream: StreamEnding]
  /// Whether the worker's stdout goes straight to the record rather than
  /// through this handle, so nothing it says passes the run as it is said.
  var writesItsOwnTranscript: Bool { get }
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

  /// A handle says what its worker writes, unless it says otherwise.
  var writesItsOwnTranscript: Bool {
    false
  }
}
