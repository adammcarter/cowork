import Darwin

/// Ends a process group: TERM to the whole group, a grace in which it may go on
/// its own, then KILL to whatever is left.
///
/// Every signal goes through `signalling` and every wait through `clock`, so
/// the grace is the caller's to turn and no real group is needed to prove it.
struct GroupStop: Sendable {
  /// How often the group is asked whether anyone in it is left.
  static let poll: Duration = .milliseconds(20)

  let signalling: any ProcessSignalling
  let clock: any Clock<Duration>
  /// Whether a cancelled wait gives up the grace at once. When false, the grace
  /// runs to its deadline whatever happens to the waiting task.
  let givesUpWhenCancelled: Bool

  /// Signals the group `leader` leads, and returns once it is gone or killed.
  func stop(
    group leader: Int32,
    gracePeriod: Duration,
  ) async {
    signalling.send(SIGTERM, to: -leader)
    let isOver = clock.expiry(after: gracePeriod)
    while signalling.send(0, to: -leader), !isOver() {
      do {
        try await clock.sleep(for: Self.poll)
      } catch {
        if givesUpWhenCancelled {
          break
        }
      }
    }
    if signalling.send(0, to: -leader) {
      signalling.send(SIGKILL, to: -leader)
    }
  }
}

private extension Clock where Duration == Swift.Duration {
  /// Whether `duration` has passed since now, asked as often as wanted.
  func expiry(after duration: Duration) -> @Sendable () -> Bool {
    let deadline = now.advanced(by: duration)
    return { [self] in now >= deadline }
  }
}
