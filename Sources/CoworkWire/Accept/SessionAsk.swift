import CoworkRecords
import CoworkWorkers

/// What a session asks its daemon for while it is attached.
public enum SessionAsk: Sendable {
  /// Start a worker on this row.
  ///
  /// The request's own origin is IGNORED and replaced with the one derived from
  /// what the session said when it attached, so a session can never file work
  /// under another session's name — and so a record can never be stamped with
  /// the daemon's own process, which would say every dispatch on the machine
  /// came from one place.
  case start(LaunchRequest, row: String)
  /// Stop one of this session's own workers. A session may not cancel work it
  /// did not start.
  case cancel(DispatchID)
}
