import CoworkDaemon
import CoworkTransport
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
    var sleepers: [ManualClockSleeper] = []
    var nextTicket: UInt64 = 0
  }

  private let dial: Mutex<Dial>
  /// How many sleepers are parked, kept where a test can wait on it.
  private let parked = Tally()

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
    let ticket = dial.withLock { dial in
      dial.nextTicket += 1
      return dial.nextTicket
    }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
        let immediate: Bool = dial.withLock { dial in
          if Task.isCancelled || deadline.turned <= dial.turned {
            return true
          }
          dial.sleepers.append(ManualClockSleeper(
            ticket: ticket,
            until: deadline.turned,
            waiter: waiter,
          ))
          parked.set("parked", to: dial.sleepers.count)
          return false
        }
        if immediate {
          if Task.isCancelled {
            waiter.resume(throwing: CancellationError())
          } else {
            waiter.resume()
          }
        }
      }
    } onCancel: {
      let waiter = self.dial.withLock { dial -> CheckedContinuation<Void, any Error>? in
        guard let index = dial.sleepers.firstIndex(where: { $0.ticket == ticket })
        else { return nil }
        let removed = dial.sleepers.remove(at: index).waiter
        parked.set("parked", to: dial.sleepers.count)
        return removed
      }
      waiter?.resume(throwing: CancellationError())
    }
  }

  /// Returns once at least `count` are waiting on the dial, or once this
  /// task is cancelled. Turning the dial before then would wake nobody.
  public func parked(atLeast count: Int) async {
    await parked.reach("parked", count)
  }

  /// Waits until `count` are parked, then moves the dial by `duration`: one
  /// lap of every loop that sleeps on this clock.
  public func advance(
    by duration: Swift.Duration,
    onceParked count: Int,
  ) async {
    await parked(atLeast: count)
    advance(by: duration)
  }

  /// Moves the dial, waking everything whose wait has been paid.
  public func advance(by duration: Swift.Duration) {
    let woken = dial.withLock { dial -> [CheckedContinuation<Void, any Error>] in
      dial.turned += duration
      dial.date = dial.date.addingTimeInterval(duration.inSeconds)
      let due = dial.sleepers.filter { $0.until <= dial.turned }
      dial.sleepers = dial.sleepers.filter { $0.until > dial.turned }
      parked.set("parked", to: dial.sleepers.count)
      return due.map(\.waiter)
    }
    for waiter in woken {
      waiter.resume()
    }
  }
}
