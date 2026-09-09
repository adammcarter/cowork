import CoworkRecords

/// WAITING ON A DISPATCH: the one call that advances what a caller knows about
/// work it started.
///
/// A suspension and never a loop. The caller parks, and whoever settles the
/// dispatch wakes it — so the answer arrives the moment the work is over rather
/// than at whatever tick somebody thought to look on, and a thousand callers
/// parked on one dispatch cost a thousand continuations and no threads.
public protocol Waiting: Sendable {
  /// Suspends until this dispatch settles, its worker stops to ask its caller
  /// something, or `bound` elapses — whichever comes first.
  ///
  /// `bound` bounds THIS CALL and never the dispatch: nothing is written, no
  /// ending is invented and no worker is signalled when it runs out. A zero
  /// bound is therefore a read, answered at once.
  func wait(for id: DispatchID, bound: Duration) async -> Waited
}
