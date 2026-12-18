import CoworkTransport
import Synchronization

/// Stands in for the kernel's process-exit watch: it remembers every watch a
/// `Readiness` asks for, so a test can count them and deliver an exit under
/// one, with no real process to start or wait for.
public final class MockProcessExits: ProcessExitWatching {
  private let watches = Mutex<[(pid: Int32, registration: UInt64)]>([])
  private let asked = Tally()

  public init() {}

  package func watch(
    _ pid: Int32,
    as registration: UInt64,
  ) -> Ready? {
    watches.withLock { $0.append((pid, registration)) }
    asked.add("watched")
    return nil
  }

  /// Returns true once `count` watches have been asked for, or false once the
  /// waiting test is cancelled first, as by its time limit.
  @discardableResult
  public func until(watches count: Int) async -> Bool {
    await asked.reach("watched", count)
    return asked.count("watched") >= count
  }

  /// Every registration a watch on `pid` was asked for, oldest first.
  public func registrations(of pid: Int32) -> [UInt64] {
    watches.withLock { $0.filter { $0.pid == pid }.map(\.registration) }
  }
}
