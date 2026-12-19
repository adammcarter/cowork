import CoworkConfig
import Foundation

/// One fixed total budget and one replaceable phase budget, both on the injected clock.
struct SessionTimers: Sendable {
  let selection: any SessionDescribing
  let clock: any Clock<Duration>
  var phase: Task<Void, Never>?
  var total: Task<Void, Never>?

  mutating func start(_ expire: @escaping @Sendable (String) async -> Void) {
    total = timer(selection.totalSeconds, reason: "total", expire: expire)
    running(expire)
  }

  mutating func running(_ expire: @escaping @Sendable (String) async -> Void) {
    phase?.cancel()
    phase = timer(selection.turnSeconds, reason: "turn", expire: expire)
  }

  mutating func awaiting(_ expire: @escaping @Sendable (String) async -> Void) {
    phase?.cancel()
    phase = timer(selection.inputWaitSeconds, reason: "input_wait", expire: expire)
  }

  func cancel() {
    phase?.cancel()
    total?.cancel()
  }

  private func timer(
    _ seconds: Int?,
    reason: String,
    expire: @escaping @Sendable (String) async -> Void,
  ) -> Task<Void, Never>? {
    guard let seconds else { return nil }
    return clock.sessionTimer(seconds: seconds, reason: reason, expire: expire)
  }
}
