import Synchronization

/// Counts under one lock, each of which a test can wait to see reach a number.
///
/// What a fake counts — asks made, lines written, sleepers parked — goes here,
/// and a test awaits the count rather than polling it on the wall clock. A wait
/// ends when the count reaches its number, or when the waiting task is
/// cancelled, so a suite's time limit still ends a test parked on one.
public final class Tally: Sendable {
  private struct Counts {
    var counts: [String: Int] = [:]
    var waiters: [TallyWaiter] = []
    var nextTicket: UInt64 = 0
  }

  private let counts = Mutex(Counts())

  public init() {}

  /// Returns only once this task is cancelled: a hold that no clock, real or
  /// manual, ever lets go of on its own.
  public static func untilCancelled() async {
    await Tally().reach("never", 1)
  }

  public func count(_ key: String) -> Int {
    counts.withLock { $0.counts[key, default: 0] }
  }

  /// Adds one to `key`, waking every wait it satisfies.
  public func add(_ key: String) {
    let woken = counts.withLock { counts in
      counts.counts[key, default: 0] += 1
      return Self.due(&counts)
    }
    for waiter in woken {
      waiter.resume()
    }
  }

  /// Sets `key` to `value`, waking every wait it satisfies.
  public func set(
    _ key: String,
    to value: Int,
  ) {
    let woken = counts.withLock { counts in
      counts.counts[key] = value
      return Self.due(&counts)
    }
    for waiter in woken {
      waiter.resume()
    }
  }

  /// Returns once `key` has reached `target`, or once this task is cancelled.
  public func reach(
    _ key: String,
    _ target: Int,
  ) async {
    let ticket = counts.withLock { counts in
      counts.nextTicket += 1
      return counts.nextTicket
    }
    await withTaskCancellationHandler {
      await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
        let isDue = counts.withLock { counts in
          if Task.isCancelled || counts.counts[key, default: 0] >= target {
            return true
          }
          counts.waiters.append(TallyWaiter(
            ticket: ticket,
            key: key,
            target: target,
            waiter: waiter,
          ))
          return false
        }
        if isDue {
          waiter.resume()
        }
      }
    } onCancel: {
      let waiter = counts.withLock { counts -> CheckedContinuation<Void, Never>? in
        guard let index = counts.waiters.firstIndex(where: { $0.ticket == ticket })
        else { return nil }
        return counts.waiters.remove(at: index).waiter
      }
      waiter?.resume()
    }
  }

  private static func due(_ counts: inout Counts) -> [CheckedContinuation<Void, Never>] {
    let current = counts.counts
    let due = counts.waiters.filter { current[$0.key, default: 0] >= $0.target }
    counts.waiters.removeAll { current[$0.key, default: 0] >= $0.target }
    return due.map(\.waiter)
  }
}
