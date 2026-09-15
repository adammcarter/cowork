import CoworkDaemon
import CoworkTransport

public actor RecordingObservation: ProcessObserving {
  public private(set) var pids: [Int32] = []

  public init() {}

  public func exit(of pid: Int32, as waiter: Waiter) async -> Ready {
    pids.append(pid)
    return await Readiness.shared.exit(of: pid, as: waiter)
  }
}
