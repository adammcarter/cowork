import CoworkContract
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Darwin
import Synchronization

/// The kernel's process table, made up: which pids live, when each was born,
/// which group it leads, and what a signal does to it.
///
/// It stands behind the three seams a daemon adopts a worker through — who a
/// pid is, when it goes, and what a signal does — so an inheritance test needs
/// no `/bin/sleep` to adopt and no kqueue to watch it go. A worker that
/// ignores TERM is a flag, and the grace before KILL is the test's own clock.
public final class MockProcessTable: ProcessIdentifying, ProcessObserving, ProcessSignalling,
  Sendable
{
  private struct Table {
    var entries: [Int32: MockProcessEntry] = [:]
    var waiters: [MockProcessExitWaiter] = []
    var nextTicket: UInt64 = 0
    var nextPid: Int32 = 40000
  }

  private let table = Mutex(Table())
  /// Counted here so a test can wait on it: "observing" for exit waits
  /// registered, and "\(signal) \(pid)" for each signal delivered.
  private let counts = Tally()

  public init() {}

  /// A process that is running now. Its group is its own unless it says
  /// otherwise; its birth is made up from its pid unless it says otherwise.
  @discardableResult
  public func start(
    pid: Int32? = nil,
    birth: ProcessStartTime? = nil,
    group: Int32? = nil,
    ignoresTerm: Bool = false,
  ) -> Int32 {
    table.withLock { table in
      let chosen = pid ?? table.nextPid
      table.nextPid = max(table.nextPid, chosen) + 1
      table.entries[chosen] = MockProcessEntry(
        birth: birth ?? ProcessStartTime(seconds: UInt64(chosen), microseconds: 1),
        group: group ?? chosen,
        ignoresTerm: ignoresTerm,
      )
      return chosen
    }
  }

  /// The birth this table gives `pid`, alive or gone.
  public func birth(of pid: Int32) -> ProcessStartTime? {
    table.withLock { $0.entries[pid]?.birth }
  }

  public func isAlive(_ pid: Int32) -> Bool {
    table.withLock { $0.entries[pid]?.isAlive ?? false }
  }

  /// The process ends of its own accord with `code`.
  public func exit(
    _ pid: Int32,
    code: Int32,
  ) {
    end([pid], status: (code & 0xFF) << 8)
  }

  /// How many exit waits have been registered so far.
  public var observations: Int {
    counts.count("observing")
  }

  /// Returns once `count` exit waits have been registered, or on cancellation.
  public func observing(atLeast count: Int) async {
    await counts.reach("observing", count)
  }

  /// Returns once `signal` has been delivered to `pid` (negative: a group).
  public func delivered(
    _ signal: Int32,
    to pid: Int32,
  ) async {
    await counts.reach("\(signal) \(pid)", 1)
  }

  public func wasDelivered(
    _ signal: Int32,
    to pid: Int32,
  ) -> Bool {
    counts.count("\(signal) \(pid)") > 0
  }

  /// A pid this table never started, or whose process has gone, is held by
  /// nobody.
  public func isAbsent(_ pid: Int32) -> Bool {
    !isAlive(pid)
  }

  public func startTime(of pid: Int32) -> ProcessStartTime? {
    table.withLock { table in
      guard let entry = table.entries[pid], entry.isAlive else { return nil }
      return entry.birth
    }
  }

  public func exit(
    of pid: Int32,
    as _: Waiter,
  ) async -> Ready {
    let ticket = table.withLock { table in
      table.nextTicket += 1
      return table.nextTicket
    }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Ready, Never>) in
        let answer: Ready? = table.withLock { table in
          guard !Task.isCancelled else { return .abandoned }
          guard let entry = table.entries[pid] else { return .exited(status: nil) }
          if let status = entry.status {
            return .exited(status: status)
          }
          table.waiters.append(MockProcessExitWaiter(
            ticket: ticket,
            pid: pid,
            continuation: continuation,
          ))
          return nil
        }
        if let answer {
          continuation.resume(returning: answer)
        }
        counts.add("observing")
      }
    } onCancel: {
      let parked = table.withLock { table -> MockProcessExitWaiter? in
        guard let index = table.waiters.firstIndex(where: { $0.ticket == ticket }) else {
          return nil
        }
        return table.waiters.remove(at: index)
      }
      parked?.continuation.resume(returning: .abandoned)
    }
  }

  @discardableResult
  public func send(
    _ signal: Int32,
    to pid: Int32,
  ) -> Bool {
    let targets: [Int32] = table.withLock { table in
      table.entries.filter { key, entry in
        entry.isAlive && (pid < 0 ? entry.group == -pid : key == pid)
      }.map(\.key)
    }
    if signal != 0 {
      counts.add("\(signal) \(pid)")
    }
    guard !targets.isEmpty else { return false }
    switch signal {
    case SIGKILL:
      end(targets, status: SIGKILL)
    case SIGTERM:
      let yielding = table.withLock { table in
        targets.filter { table.entries[$0]?.ignoresTerm == false }
      }
      end(yielding, status: SIGTERM)
    default:
      break
    }
    return true
  }

  public func group(of pid: Int32) -> Int32? {
    table.withLock { table in
      guard let entry = table.entries[pid], entry.isAlive else { return nil }
      return entry.group
    }
  }

  private func end(
    _ pids: [Int32],
    status: Int32,
  ) {
    let woken = table.withLock { table -> [MockProcessExitWaiter] in
      for pid in pids where table.entries[pid]?.isAlive == true {
        table.entries[pid]?.status = status
      }
      let due = table.waiters.filter { pids.contains($0.pid) }
      table.waiters.removeAll { pids.contains($0.pid) }
      return due
    }
    for waiter in woken {
      let status = table.withLock { $0.entries[waiter.pid]?.status }
      waiter.continuation.resume(returning: .exited(status: status))
    }
  }
}
