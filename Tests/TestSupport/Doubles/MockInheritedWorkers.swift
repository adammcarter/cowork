import CoworkContract
import CoworkRecords
import Foundation

/// Workers a previous daemon left running, as records whose pids live in a
/// made-up process table rather than as real `/bin/sleep` processes. The
/// daemon adopting them reads their identity, watches them and signals them
/// through that table.
public struct MockInheritedWorkers: Sendable {
  public let pids: [Int32]
  private let processes: MockProcessTable

  public init(
    _ drafts: [Record],
    records: any RecordStoring,
    processes: MockProcessTable,
  ) async throws {
    var pids: [Int32] = []
    for draft in drafts {
      let pid = processes.start()
      var record = draft
      record.pid = pid
      record.processStartTime = processes.birth(of: pid)
      record.launchFiles = []
      try await records.create(record)
      pids.append(pid)
    }
    self.pids = pids
    self.processes = processes
  }

  /// Every one of them ends of its own accord.
  public func stop() {
    for pid in pids {
      processes.exit(pid, code: 0)
    }
  }
}
