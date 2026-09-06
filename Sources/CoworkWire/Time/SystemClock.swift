import Foundation

/// `Clocking` on the machine's own clock: wall time for age, and a continuous
/// clock for waiting, because a wait must not shorten or lengthen when
/// somebody changes the machine's time zone or the network corrects its date.
public struct SystemClock: Clocking {
  public init() {}

  public var now: Date {
    Date()
  }

  public func sleep(for duration: Duration) async {
    try? await ContinuousClock().sleep(for: duration)
  }
}
