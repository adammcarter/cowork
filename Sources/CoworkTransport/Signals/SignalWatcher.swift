import Darwin

/// `SignalWatching` on the real signal.
///
/// The disposition is set to ignore first and the delivery observed
/// separately, which is the only order that works: the default disposition for
/// a stop kills the process before any Swift runs, so a watch installed after
/// it would never see anything. Ignoring it does not lose the delivery — the
/// kernel's queue still reports it — it only stops the kernel from acting first.
public struct SignalWatcher: SignalWatching {
  private let number: Int32
  private let readiness: Readiness

  public init(watching number: Int32 = SIGTERM, readiness: Readiness = .shared) {
    self.number = number
    self.readiness = readiness
  }

  public func stops() async -> AsyncStream<Void> {
    signal(number, SIG_IGN)
    return await readiness.signals(number)
  }
}
