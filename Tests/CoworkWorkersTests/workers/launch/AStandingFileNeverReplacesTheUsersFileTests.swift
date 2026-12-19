import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.a-standing-file-never-replaces-the-users-file", .timeLimit(.minutes(1)))
struct AStandingFileNeverReplacesTheUsersFileTests {
  // @use-case:workers.launch.a-standing-file-never-replaces-the-users-file#unit-tests.an-existing-name-refuses-launch-and-survives-settlement
  @Test(arguments: [
    "file",
    "symlink",
    "dangling",
    "directory",
  ])
  func `an existing name refuses launch and survives settlement`(kind: String) async throws {
    let root = try TemporaryRoot()
    let stage = LaunchStage()
    let files = LaunchFileWriter(records: stage.records, scratch: root.url.path)
    // The carrier's own path, under cowork's records rather than the workspace.
    let carrier = URL(filePath: files.standingDirectory(for: stage.id))
    try FileManager.default.createDirectory(at: carrier, withIntermediateDirectories: true)
    let target = carrier.appending(path: "指示.md")
    let victim = root.url.appending(path: "owner.md")
    try Data("owner text".utf8).write(to: victim)
    try place(kind, at: target, pointingAt: victim)
    let before = try FileManager.default.attributesOfItem(atPath: target.path)
    let launcher = launcher(stage, template: "{workspace}/指示.md", files: files)
    var refusal: LaunchRefusal?
    do {
      let handle = try await launcher.launch(
        stage.request(workspace: root.url.path, standingText: "replacement"), as: "c",
      )
      _ = try await handle.settled()
    } catch let error as LaunchRefusal {
      refusal = error
    }
    guard case let .unwritable(path, _)? = refusal else {
      Issue
        .record(
          "expected a launch refusal naming the existing file, got \(String(describing: refusal))",
        )
      return
    }
    #expect(path == target.path)
    #expect(await stage.spawner.specs.isEmpty)
    #expect(await stage.records.read(stage.id)?.state == .failed)
    let after = try FileManager.default.attributesOfItem(atPath: target.path)
    #expect(before[.systemFileNumber] as? UInt64 == after[.systemFileNumber] as? UInt64)
    #expect(try Data(contentsOf: victim) == Data("owner text".utf8))
    if kind == "file" {
      #expect(try Data(contentsOf: target) == Data("owner text".utf8))
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: carrier.path) == ["指示.md"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.url.path)
      .contains("owner.md"))
  }

  // @use-case:end workers.launch.a-standing-file-never-replaces-the-users-file#unit-tests.an-existing-name-refuses-launch-and-survives-settlement

  // @use-case:workers.launch.a-standing-file-never-replaces-the-users-file#unit-tests.concurrent-creators-have-one-winner-and-losers-cannot-clean-it-up
  @Test func `concurrent creators have one winner and losers cannot clean it up`() async throws {
    let root = try TemporaryRoot()
    let target = root.url.appending(path: "standing.md")
    let records: any RecordStoring = MemoryRecordStore()
    let writer: any LaunchFileWriting = LaunchFileWriter(records: records)
    let ids = (1 ... 8).map(DaemonStage.id)
    for id in ids {
      try await records.create(RecordStage.record(id))
    }
    let winners = await withTaskGroup(of: DispatchID?.self, returning: [DispatchID].self) { group in
      for id in ids {
        group.addTask {
          do {
            try await writer.write(id.value, to: target.path, for: id, role: .standing)
            return id
          } catch { return nil }
        }
      }
      var winners: [DispatchID] = []
      for await winner in group {
        if let winner {
          winners.append(winner)
        }
      }
      return winners
    }
    #expect(winners.count == 1)
    let winner = try #require(winners.first)
    let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    for id in ids where id != winner {
      _ = try await writer.removeAll(for: id)
    }
    #expect(try String(contentsOf: target, encoding: .utf8) == winner.value)
    _ = try await writer.removeAll(for: winner)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.url.path).isEmpty)
  }
  // @use-case:end workers.launch.a-standing-file-never-replaces-the-users-file#unit-tests.concurrent-creators-have-one-winner-and-losers-cannot-clean-it-up
}

private extension AStandingFileNeverReplacesTheUsersFileTests {
  func place(_ kind: String, at target: URL, pointingAt victim: URL) throws {
    switch kind {
    case "file": try Data("owner text".utf8).write(to: target)
    case "directory":
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
    default:
      try FileManager.default.createSymbolicLink(
        at: target,
        withDestinationURL: kind == "dangling" ? victim
          .appendingPathExtension("missing") : victim,
      )
    }
  }

  func launcher(
    _ stage: LaunchStage, template: String, files: any LaunchFileWriting,
  ) -> any Launching {
    var row = LaunchStage.minimalRow()
    row.standingFile = template
    row.standingArgs = ["{standing_file}"]
    return Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": row],
      ),
      records: stage.records,
      output: stage.output,
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/bin/cowork",
      files: files,
      clock: ManualClock(),
    )
  }
}
