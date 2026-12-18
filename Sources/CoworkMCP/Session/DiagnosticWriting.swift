/// Where a session's diagnostic lines go: one whole line per call, already
/// rendered. On the SDK session that is the process's stderr, which the
/// harness keeps as the server's log; stdout carries protocol frames only.
public protocol DiagnosticWriting: Sendable {
  /// Writes one rendered line; a line that cannot be written is dropped.
  func write(_ line: String) async
}
