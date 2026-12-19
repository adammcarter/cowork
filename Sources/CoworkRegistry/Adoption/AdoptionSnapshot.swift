import CoworkContract
import CoworkRecords

/// Session history beside a daemon greeting, captured at different times.
/// A reported id is an observation, never proof of current custody or identity.
public struct AdoptionSnapshot: Sendable {
  public let ledger: LedgerSnapshot
  /// Nil: no greeting supplied. Empty: the daemon reported no resuming work.
  /// Retained verbatim, including ids whose records changed or disappeared.
  public let reportedResuming: [DispatchID]?
  /// Daemon-wide diagnostics, not attributed to this session by the registry.
  public let daemonNotes: [String]

  public init(
    ledger: LedgerSnapshot,
    reportedResuming: [DispatchID]?,
    daemonNotes: [String],
  ) {
    self.ledger = ledger
    self.reportedResuming = reportedResuming
    self.daemonNotes = daemonNotes
  }
}
