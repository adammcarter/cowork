import CoworkContract
import CoworkRecords
import CoworkWorkers

public actor MockStatedProcessIdentity: ProcessIdentifying {
  private var stated: ProcessStartTime?
  public private(set) var pids: [Int32] = []

  public init(_ stated: ProcessStartTime?) {
    self.stated = stated
  }

  public func change(to start: ProcessStartTime?) {
    stated = start
  }

  public func startTime(of pid: Int32) -> ProcessStartTime? {
    pids.append(pid)
    return stated
  }
}
