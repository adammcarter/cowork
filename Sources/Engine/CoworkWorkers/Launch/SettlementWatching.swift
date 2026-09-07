import CoworkRecords

/// Told when a dispatch has SETTLED, by the one gate every settlement goes
/// through.
///
/// Settled and not merely ended: the record is written, the output sealed and
/// the launch's files removed before this is said, so nobody woken by it can
/// read a record that is about to change underneath them.
///
/// It exists so that anything holding waiters — a registry, a monitor, a session
/// — is fed by the settlement path that already runs, rather than keeping a
/// second account of how dispatches end and having to keep the two in step.
public protocol SettlementWatching: Sendable {
  func settled(_ id: DispatchID, with ending: Ending) async
}
