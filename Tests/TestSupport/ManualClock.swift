import CoworkWire
import Foundation

/// `Clocking` on a dial the test turns: a fortnight passes in a millisecond.
///
/// Both halves come off the same dial, so a test that ages a transcript by a
/// fortnight also gives the retirement watch a fortnight of ticks — the two
/// cannot drift apart, which is the whole reason they are one protocol.
public actor ManualClock: Clocking {
  public private(set) var now: Date
  private var elapsed: Duration = .zero
  private var sleepers: [(until: Duration, waiter: CheckedContinuation<Void, Never>)] = []

  public init(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
    self.now = now
  }

  public func sleep(for duration: Duration) async {
    let wake = elapsed + duration
    await withCheckedContinuation { waiter in
      sleepers.append((wake, waiter))
    }
  }

  /// Moves the dial, waking everything whose wait has been paid.
  public func advance(by duration: Duration) {
    elapsed += duration
    now = now.addingTimeInterval(duration.inSeconds)
    let due = sleepers.filter { $0.until <= elapsed }
    sleepers = sleepers.filter { $0.until > elapsed }
    for sleeper in due {
      sleeper.waiter.resume()
    }
  }
}
