import CoworkRecords
import Foundation

/// Cleanup reads the same durable manifest after a restart as in the launching process.
public actor LaunchFileWriter: LaunchFileWriting {
  private var written: [DispatchID: [WrittenLaunchFile]] = [:]
  private let records: any RecordStoring
  private let scratch: String

  public init(records: any RecordStoring, scratch: String = NSTemporaryDirectory()) {
    self.records = records
    self.scratch = scratch
  }

  public func write(_ contents: String, to path: String, for id: DispatchID) async throws {
    let plan = try WrittenLaunchFile.plan(at: URL(fileURLWithPath: path))
    try await records.plan(plan, for: id)
    let file = try WrittenLaunchFile(contents, as: plan)
    written[id, default: []].append(file)
  }

  public nonisolated func toolServerConfigPath(for id: DispatchID) -> String {
    URL(filePath: scratch).appending(path: "cowork-\(id.value)-servers.json").path
  }

  public func removeAll(for id: DispatchID) async throws -> [String] {
    guard let record = try await records.read(id) else { throw RecordStoreFailure.notFound(id) }
    if try await records.shouldRemoveIsolatedHome(for: id) {
      let homes = FileIsolatedHomes(root: records.workspaceRoot?.deletingLastPathComponent())
      if let home = record.launchFacts?.isolatedHome {
        if home.isPresent {
          try await homes.reclaim(home)
        }
      } else {
        try await homes.remove(for: id)
      }
    }
    guard let manifest = record.launchFiles else {
      return ["launch-file manifest unavailable; historical cleanup unproven"]
    }
    var notes: [String] = []
    for file in manifest {
      if let held = written[id]?.first(where: { $0.plan == file }) {
        notes += try held.remove()
      } else {
        notes += try WrittenLaunchFile.remove(file)
      }
    }
    written[id] = nil
    return notes
  }
}
