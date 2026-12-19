import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.ended-claims-are-retried-after-owner-loss", .timeLimit(.minutes(1)))
struct EndedClaimsAreRetriedAfterOwnerLossTests {
  // @use-case:daemon.inheritance.ended-claims-are-retried-after-owner-loss#unit-tests.a-skipped-ending-is-still-recoverable
  @Test func `a skipped ending is still recoverable`() async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let pid = processes.start()
    let birth = try #require(processes.birth(of: pid))
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = birth
    record.ending = Ending(state: .cancelled, at: Date())
    record.launchFiles = []
    let id = record.id
    try await stage.records.create(record)
    let claim = try await stage.lock.takeOwnership(at: "/records/.draining/\(record.id.value)")
    let rig = DaemonRig(stage: stage, processes: processes)
    let (running, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    #expect(processes.startTime(of: pid) == birth)
    #expect(try await stage.records.read(record.id)?.completion == nil)
    #expect(await stage.output.read(.stdout, of: record.id).sealed == false)
    #expect(processes.observations == 0, "nobody watches a worker whose claim is held")

    await claim.release()

    // The manual clock drives retry admission, not the exit or the settlement.
    try #require(await ticking(stage.clock, by: .seconds(60)) {
      await processes.observing(atLeast: 1)
      return !Task.isCancelled
    })
    try #require(await stage.completed(1))
    #expect(!processes.isAlive(pid))
    #expect(await stage.output.read(.stdout, of: id).sealed)
    #expect(try await stage.records.read(id)?.ending == record.ending)
    await rig.stop(running)
    await session.hangUp()
  }
  // @use-case:end daemon.inheritance.ended-claims-are-retried-after-owner-loss#unit-tests.a-skipped-ending-is-still-recoverable
}
