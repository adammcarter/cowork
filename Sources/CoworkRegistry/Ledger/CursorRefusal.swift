/// A cursor the reader cannot continue from: expired, foreign, malformed, for
/// another query, or past what the stream still holds.
///
/// One owner for `cursor.invalid`, low enough that the daemon, which pages the
/// ledger and the output streams, and the tools, which page what the daemon
/// gave them, both say it through the same type.
public enum CursorRefusal: Error, Equatable, Sendable {
  /// What was wrong with the cursor, kept for the log.
  case invalid(String)
}
