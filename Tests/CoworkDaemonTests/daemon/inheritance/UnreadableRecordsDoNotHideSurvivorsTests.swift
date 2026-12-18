import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.unreadable-records-do-not-hide-survivors", .timeLimit(.minutes(1)))
struct UnreadableRecordsDoNotHideSurvivorsTests {
  // @use-case:daemon.inheritance.unreadable-records-do-not-hide-survivors#unit-tests.bad-neighbors-are-named-and-readable-survivors-still-resume
  @Test(arguments: [false, true])
  func `bad neighbors are named and readable survivors still resume`(
    _ unreadable: Bool,
  ) async throws {
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records")
    let store = FileRecordStore(root: root)
    let processes = MockProcessTable()
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(1), stage.leftRunning(3)],
      records: store,
      processes: processes,
    )
    try await store.create(stage.leftRunning(2))
    let bad = DaemonStage.id(2)
    let file = root.appending(path: "dispatches/\(bad.value)/record.json")
    if unreadable {
      try FileManager.default.removeItem(at: file)
      try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
    } else {
      try Data("undecodable".utf8).write(to: file)
    }
    let expected = [DaemonStage.id(1), DaemonStage.id(3)]
    #expect(try await store.running().map(\.id) == expected)
    let rig = DaemonRig(
      stage: stage,
      recordsPath: root.path(),
      records: store,
      output: FileOutputStore(root: root),
      processes: processes,
    )
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    #expect(await rig.daemon.attachments.live(for: "s_one") == expected)
    if case let .serving(notes, resuming) = await session.greeting {
      #expect(resuming == expected)
      #expect(notes.contains { $0.contains(bad.value) && $0.contains("unreadable") })
    } else {
      Issue.record("readable survivors must still be served")
    }
    #expect(await rig.daemon.attachments.holding(bad) == nil)
    await rig.stop(task)
  }

  // @use-case:end daemon.inheritance.unreadable-records-do-not-hide-survivors#unit-tests.bad-neighbors-are-named-and-readable-survivors-still-resume

  // @use-case:daemon.inheritance.unreadable-records-do-not-hide-survivors#unit-tests.an-enumeration-failure-refuses-startup
  @Test func `an enumeration failure refuses startup`() async throws {
    let stage = try DaemonStage()
    let root = stage.root.url
    try Data("not a directory".utf8).write(to: root.appending(path: "dispatches"))
    let rig = DaemonRig(stage: stage, records: FileRecordStore(root: root))
    let (task, _) = rig.start()
    if case let .refused(message, _) = await task.value {
      #expect(message.contains("unreadable"))
    } else {
      Issue.record("a root read fault is not successful inheritance of nothing")
    }
    await rig.stop(task)
  }
  // @use-case:end daemon.inheritance.unreadable-records-do-not-hide-survivors#unit-tests.an-enumeration-failure-refuses-startup
}
