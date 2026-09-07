import CoworkWire
import Foundation
import Synchronization

/// Swift's `Clock` and the daemon's `WallClock` on one dial the test turns: a
/// fortnight passes in a millisecond.
///
/// Both come off the same dial, so a test that ages a transcript by a fortnight
/// also gives the retirement watch a fortnight of ticks — the two cannot drift
/// apart. A `Mutex` rather than an actor because `Clock.now` is a synchronous
/// requirement, and every sleeper is a parked continuation woken by `advance`.
public final class ManualClock: Clock, WallClock, Sendable {
  /// A point on the dial: how far it has been turned since the clock was made.
  public struct Instant: InstantProtocol, Sendable {
    public typealias Duration = Swift.Duration
    let turned: Swift.Duration

    public func advanced(by duration: Swift.Duration) -> Instant {
      Instant(turned: turned + duration)
    }

    public func duration(to other: Instant) -> Swift.Duration {
      other.turned - turned
    }

    public static func < (lhs: Instant, rhs: Instant) -> Bool {
      lhs.turned < rhs.turned
    }
  }

  private struct Dial {
    var turned: Swift.Duration = .zero
    var date: Date
    var sleepers: [(until: Swift.Duration, waiter: CheckedContinuation<Void, Never>)] = []
  }

  private let dial: Mutex<Dial>

  public init(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
    dial = Mutex(Dial(date: now))
  }

  public var now: Instant {
    Instant(turned: dial.withLock { $0.turned })
  }

  public var minimumResolution: Swift.Duration {
    .zero
  }

  public var date: Date {
    dial.withLock { $0.date }
  }

  /// How many are waiting on the dial right now.
  ///
  /// A test turns the dial to give the daemon its next tick, and turning it
  /// while the daemon is BETWEEN ticks wakes nobody: the tick is spent and
  /// nothing happens. On a busy machine that is how a fortnight of ticks runs
  /// out before the daemon has had a handful — measured 2026-09-06, where it
  /// left the test waiting on a departure that never came.
  public var sleeping: Int {
    dial.withLock { $0.sleepers.count }
  }

  public func sleep(until deadline: Instant, tolerance _: Swift.Duration?) async throws {
    await withCheckedContinuation { waiter in
      let due = dial.withLock { dial -> Bool in
        if deadline.turned <= dial.turned {
          return true
        }
        dial.sleepers.append((deadline.turned, waiter))
        return false
      }
      if due {
        waiter.resume()
      }
    }
  }

  /// Moves the dial, waking everything whose wait has been paid.
  public func advance(by duration: Swift.Duration) {
    let woken = dial.withLock { dial -> [CheckedContinuation<Void, Never>] in
      dial.turned += duration
      dial.date = dial.date.addingTimeInterval(duration.inSeconds)
      let due = dial.sleepers.filter { $0.until <= dial.turned }
      dial.sleepers = dial.sleepers.filter { $0.until > dial.turned }
      return due.map(\.waiter)
    }
    for waiter in woken {
      waiter.resume()
    }
  }
}
