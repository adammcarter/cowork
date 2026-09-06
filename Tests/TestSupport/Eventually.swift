import Foundation

/// Waits for something another task is doing to become true.
///
/// The daemon answers each session on a task of its own, so there is nothing a
/// test holds that can be awaited for it. The alternative to polling is a sleep
/// long enough to be slow and short enough to be flaky, which is how a suite
/// starts passing on Tuesdays.
public func eventually(
  within: Duration = .seconds(5),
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
