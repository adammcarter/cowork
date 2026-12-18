/// Told each time a count inside the transport moves: a wait parked or ended,
/// bytes queued or taken, a turn left waiting or given.
///
/// Nothing in a running daemon watches. A test does, so it can wait for the
/// count it is about to read rather than poll for it on the wall clock.
package protocol CountWatching: Sendable {
  /// `what` now stands at `value`. Said synchronously, on the isolation of
  /// whatever moved it, so a watcher must not suspend or call back.
  func counted(
    _ what: String,
    is value: Int,
  )
}
