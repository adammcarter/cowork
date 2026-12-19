import CoworkContract
import CoworkFiles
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

  public func write(
    _ contents: String, to path: String, for id: DispatchID, role: LaunchFileRole,
  ) async throws {
    let plan = try WrittenLaunchFile.plan(at: URL(fileURLWithPath: path), role: role)
    try await records.plan(plan, for: id)
    let file = try WrittenLaunchFile(contents, as: plan)
    written[id, default: []].append(file)
  }

  public nonisolated func toolServerConfigPath(for id: DispatchID) -> String {
    URL(filePath: scratch).appending(path: "cowork-\(id.value)-servers.json").path
  }

  /// A record store that can locate one gives the records root; a store that
  /// cannot still never answers with a workspace, only with private scratch.
  public nonisolated func standingDirectory(for id: DispatchID) -> String {
    records.standingDirectory(for: id)?.path
      ?? URL(filePath: scratch).appending(path: "cowork-standing-\(id.value)").path
  }

  public func removeAll(for id: DispatchID) async throws -> LaunchCleanup {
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
      return LaunchCleanup(notes: ["launch-file manifest unavailable; historical cleanup unproven"])
    }
    var notes: [String] = []
    var standing: StandingCleanup?
    for file in manifest {
      // A carrier that cannot be unlinked is a fact about this dispatch, not a
      // settlement fault: the record says `failed` and the dispatch completes.
      // Anything else still throws, because nothing else has a word to report.
      do {
        let outcome = try remove(file, for: id)
        notes += outcome.notes
        if file.role == .standing {
          standing = outcome.alreadyAbsent ? .alreadyAbsent : .removed
        }
      } catch {
        guard file.role == .standing else { throw error }
        standing = .failed
        notes.append("standing carrier could not be removed: \(file.path)")
      }
    }
    written[id] = nil
    // The carrier's own directory is cowork's and goes with the carrier — but
    // only when nothing is left in it. A worker that put a file of its own at
    // that name keeps it; cowork removes what it created and nothing else.
    if standing != nil, let directory = records.standingDirectory(for: id),
       (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true
    {
      try? FileManager.default.removeItem(at: directory)
    }
    return LaunchCleanup(notes: notes, standing: standing)
  }

  private func remove(_ file: LaunchFile, for id: DispatchID) throws -> Removal {
    if let held = written[id]?.first(where: { $0.plan == file }) {
      return try held.remove()
    }
    return try WrittenLaunchFile.remove(file)
  }
}
