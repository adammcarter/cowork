import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite(
  "daemon.inheritance.the-age-sweep-preserves-uncompleted-and-claimed-dispatches",
  .timeLimit(.minutes(1)),
)
struct TheAgeSweepPreservesUncompletedAndClaimedDispatchesTests {
  // @use-case:daemon.inheritance.the-age-sweep-preserves-uncompleted-and-claimed-dispatches#unit-tests.retention-requires-completion-and-released-custody
  @Test func `retention requires completion and released custody`() async throws {
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records")
    let completing = MockGatedRecords(FileRecordStore(root: root))
    let records: any RecordStoring = completing
    let locks: any Locking = FileLock()
    let old = stage.clock.date.addingTimeInterval(-30 * 24 * 60 * 60)
    for number in 1 ... 4 {
      let id = DaemonStage.id(number)
      var record = stage.leftRunning(number)
      record.ending = Ending(state: .succeeded, at: old)
      record.launchFiles = []
      try await records.create(record)
      if number <= 2 {
        try await records.complete(id, with: Completion(at: old, processObserved: true))
      }
    }
    let completedClaim = try await locks
      .takeOwnership(at: root.appending(path: ".draining/\(DaemonStage.id(2).value)").path)
    let unfinishedClaim = try await locks
      .takeOwnership(at: root.appending(path: ".draining/\(DaemonStage.id(4).value)").path)
    let rig = DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: records,
      output: FileOutputStore(root: root),
      locking: locks,
    )
    let (running, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    #expect(try await records.read(DaemonStage.id(1)) != nil)
    #expect(try await records.read(DaemonStage.id(2))?.completion != nil)
    #expect(try await records.read(DaemonStage.id(3))?.completion != nil)
    #expect(try await records.read(DaemonStage.id(4)) != nil)
    #expect(try await records.read(DaemonStage.id(4))?.completion == nil)
    await completedClaim.release()
    await unfinishedClaim.release()
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await completing.until { $0.completed.contains(DaemonStage.id(4)) }
    })
    #expect(try await records.read(DaemonStage.id(4)) != nil)
    await rig.stop(running)
  }
  // @use-case:end daemon.inheritance.the-age-sweep-preserves-uncompleted-and-claimed-dispatches#unit-tests.retention-requires-completion-and-released-custody
}
