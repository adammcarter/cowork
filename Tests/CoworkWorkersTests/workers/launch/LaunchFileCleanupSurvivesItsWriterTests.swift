import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.launch-file-cleanup-survives-its-writer", .timeLimit(.minutes(1)))
struct LaunchFileCleanupSurvivesItsWriterTests {
  // @use-case:workers.launch.launch-file-cleanup-survives-its-writer#unit-tests.fresh-writer
  @Test(arguments: ["original", "missing", "replacement", "symlink", "ancestor"])
  func `fresh writer`(change: String) async throws {
    let root = try TemporaryRoot()
    let records: any RecordStoring = FileRecordStore(root: root.url)
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    let target = root.url.appending(path: "workspace/config.json")
    let writer: any LaunchFileWriting = LaunchFileWriter(records: records)
    try await writer.write("ours", to: target.path, for: id)
    let manifest = try #require(try await records.read(id)?.launchFiles)
    #expect(manifest.count == 1)
    #expect(manifest.first?.path == target.path)
    switch change {
    case "missing": try FileManager.default.removeItem(at: target)
    case "replacement": try Data("replacement".utf8).write(to: target, options: .atomic)
    case "symlink":
      try FileManager.default.removeItem(at: target)
      try FileManager.default.createSymbolicLink(
        atPath: target.path,
        withDestinationPath: "/dev/null",
      )
    case "ancestor":
      try FileManager.default.moveItem(
        at: target.deletingLastPathComponent(),
        to: root.url.appending(path: "old"),
      )
      try FileManager.default.createDirectory(
        at: target.deletingLastPathComponent(),
        withIntermediateDirectories: false,
      )
      try Data("replacement".utf8).write(to: target)
    default: break
    }
    let fresh: any LaunchFileWriting = LaunchFileWriter(records: FileRecordStore(root: root.url))
    let notes = try await fresh.removeAll(for: id).notes
    if change == "original" || change == "missing" {
      #expect(notes.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: target.path))
    } else {
      #expect(!notes.isEmpty)
      #expect(FileManager.default.fileExists(atPath: target.path))
    }
  }

  // @use-case:end workers.launch.launch-file-cleanup-survives-its-writer#unit-tests.fresh-writer

  // @use-case:workers.launch.launch-file-cleanup-survives-its-writer#unit-tests.manifest-precedes-materialization
  @Test func `manifest precedes materialization`() async throws {
    let root = try TemporaryRoot()
    let records = MockHeldStorage()
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    await records.hold("launchFile")
    let target = root.url.appending(path: "config.json")
    let writer: any LaunchFileWriting = LaunchFileWriter(records: records)
    let writing = Task { try await writer.write("ours", to: target.path, for: id) }
    try #require(await records.until { $0.isHolding })
    #expect(!FileManager.default.fileExists(atPath: target.path))
    await records.release()
    try await writing.value
    #expect(await records.records.read(id)?.launchFiles?.count == 1)
    _ = try await writer.removeAll(for: id)
  }
  // @use-case:end workers.launch.launch-file-cleanup-survives-its-writer#unit-tests.manifest-precedes-materialization
}
