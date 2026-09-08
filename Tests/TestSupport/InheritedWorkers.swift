import CoworkRecords
import CoworkWorkers
import Foundation

/// Live inheritance fixtures carry real process identities. A legacy record
/// alone cannot stand in for a surviving worker under the completion contract.
public struct InheritedWorkers: Sendable {
  private let processes: [any ProcessHandle]

  public init(_ drafts: [Record], records: any RecordStoring) async throws {
    var started: [any ProcessHandle] = []
    do {
      for draft in drafts {
        let process = try await ProcessSpawner().spawn(ProcessSpec(
          executable: "/bin/sleep",
          arguments: [
            "600",
          ],
          environment: [:],
          workingDirectory: "/",
        ))
        started.append(process)
        guard let birth = SystemProcessIdentity().startTime(of: process.pid) else {
          throw POSIXError(.ESRCH)
        }
        var record = draft
        record.pid = process.pid
        record.processStartTime = birth
        record.launchFiles = []
        try await records.create(record)
      }
    } catch {
      for process in started {
        await process.stop(gracePeriod: .zero)
      }
      throw error
    }
    processes = started
  }

  public func stop() async {
    for process in processes {
      await process.stop(gracePeriod: .zero)
    }
  }
}
