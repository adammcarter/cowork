import CoworkCLI
import CoworkRecords
import Foundation

public actor FakeMonitor: MonitorReading, MonitorWriting {
  public nonisolated let recordsRoot: String
  public private(set) var lines: [String] = []
  var snapshots: [[Record]]
  var sizes: [WorkerStream: Int] = [:]
  var unreadable: Set<WorkerStream> = []
  public init(_ snapshots: [[Record]], recordsRoot: String = "/fake/records") {
    self.snapshots = snapshots
    self.recordsRoot = recordsRoot
  }

  /// How much this channel has received, as the monitor will read it.
  public func wrote(_ count: Int, to stream: WorkerStream) {
    sizes[stream] = count
  }

  /// cowork's own transcript read for this channel fails from now on.
  public func breakReads(of stream: WorkerStream) {
    unreadable.insert(stream)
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

  public func size(_ stream: WorkerStream, of id: DispatchID) throws -> Int {
    guard !unreadable.contains(stream) else { throw CocoaError(.fileReadCorruptFile) }
    return sizes[stream] ?? 0
  }

  public func line(_ value: String) {
    lines.append(value)
  }
}
