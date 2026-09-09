import CoworkCLI
import CoworkRecords

public actor FakeMonitor: MonitorReading, MonitorWriting {
  public private(set) var lines: [String] = []
  var snapshots: [[Record]]
  public init(_ snapshots: [[Record]]) {
    self.snapshots = snapshots
  }

  public func resolve(_ token: String) -> DispatchID? {
    snapshots.first?.first?.id
  }

  public func records(session: String?, ids: [DispatchID]) -> [Record] {
    if snapshots.count > 1 {
      return snapshots.removeFirst()
    }
    return snapshots.first ?? []
  }

  public func bytes(_ id: DispatchID) -> Int {
    0
  }

  public func line(_ value: String) {
    lines.append(value)
  }
}
