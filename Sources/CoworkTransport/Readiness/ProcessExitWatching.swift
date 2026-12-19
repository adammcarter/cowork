/// Asks to be told when a process exits.
///
/// `Readiness` asks once per pid, however many wait on it, and hears each exit
/// back through `processExited(_:registration:status:)`. In a running daemon
/// this is the kernel's EVFILT_PROC on the readiness queue; a test hands in one
/// it drives itself, so no real process has to exit.
package protocol ProcessExitWatching: Sendable {
  /// Watches `pid`, its exit to be reported under `registration`. Returns nil
  /// when the watch is in place, or the wait's outcome when it cannot be.
  func watch(
    _ pid: Int32,
    as registration: UInt64,
  ) -> Ready?
}
