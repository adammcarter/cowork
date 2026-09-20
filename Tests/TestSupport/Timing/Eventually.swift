import Foundation

/// Waits for something another task is doing to become true.
///
/// The daemon answers each session on a task of its own, so there is nothing a
/// test holds that can be awaited for it. The alternative to polling is a sleep
/// long enough to be slow and short enough to be flaky, which is how a suite
/// starts passing on Tuesdays.
public func eventually(
  within: Duration = .default,
  _ condition: @Sendable () async -> Bool,
) async -> Bool {
  let deadline = ContinuousClock().now + within
  while ContinuousClock().now < deadline {
    if await condition() {
      return true
    }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return await condition()
}

public extension Duration {
  /// How long a wait is given before it counts as a failure.
  ///
  /// Five seconds is right on the machine this suite was written on and wrong
  /// on a build runner, which is several times slower at everything that
  /// touches a process or a disk — measured 2026-09-20, when a suite green
  /// here failed thirty-two ways there, almost all of it waits that had not
  /// finished yet.
  ///
  /// The bound is not a measurement. Nothing is asserted about how long a
  /// thing took; it is the point at which we stop believing it will happen at
  /// all. So a generous bound costs a fast machine nothing — `eventually`
  /// returns the moment its condition holds — and costs a slow one a passing
  /// suite. Where a duration IS the thing under test, the test says so itself
  /// rather than relying on this.
  ///
  /// Shorter locally so a genuine failure is reported in seconds rather than
  /// half a minute.
  static var `default`: Duration {
    ProcessInfo.processInfo.environment["CI"] == nil ? .seconds(5) : .seconds(45)
  }
}
