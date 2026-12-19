import CoworkDaemon
import CoworkTransport

public actor ImmediateObservation: ProcessObserving {
  private let result: Ready
  public private(set) var pids: [Int32] = []

  public init(_ result: Ready = .exited(status: 0)) {
    self.result = result
  }

  public func exit(of pid: Int32, as waiter: Waiter) -> Ready {
    pids.append(pid)
    return result
  }
}
