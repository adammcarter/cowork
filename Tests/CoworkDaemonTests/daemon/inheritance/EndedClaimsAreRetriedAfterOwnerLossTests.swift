import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.ended-claims-are-retried-after-owner-loss")
struct EndedClaimsAreRetriedAfterOwnerLossTests {
  // @use-case:daemon.inheritance.ended-claims-are-retried-after-owner-loss#unit-tests.a-skipped-ending-is-still-recoverable
  @Test func `a skipped ending is still recoverable`() async throws {
    let stage = try DaemonStage()
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let birth = try #require(SystemProcessIdentity().startTime(of: process.pid))
    var record = stage.leftRunning(1)
    record.pid = process.pid
    record.processStartTime = birth
    record.ending = Ending(state: .cancelled, at: Date())
    record.launchFiles = []
    let id = record.id
    try await stage.records.create(record)
    let claim = try await stage.lock.takeOwnership(at: "/records/.draining/\(record.id.value)")
    let observer = RecordingObservation()
    let rig = DaemonRig(stage: stage, observing: observer)
    let (running, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    #expect(SystemProcessIdentity().startTime(of: process.pid) == birth)
    #expect(try await stage.records.read(record.id)?.completion == nil)
    #expect(await stage.output.read(.stdout, of: record.id).sealed == false)
    await claim.release()
    // The manual clock drives retry admission, not the kernel exit or settlement.
    #expect(await turning(stage.clock, until: { await observer.pids == [process.pid] }))
    #expect(await eventually {
      await (try? stage.records.read(id))?.completion != nil
    })
    #expect(SystemProcessIdentity().startTime(of: process.pid) == nil)
    #expect(await stage.output.read(.stdout, of: record.id).sealed)
    #expect(try await stage.records.read(record.id)?.ending == record.ending)
    await process.stop(gracePeriod: .zero)
    await rig.stop(running)
  }
  // @use-case:end daemon.inheritance.ended-claims-are-retried-after-owner-loss#unit-tests.a-skipped-ending-is-still-recoverable
}
