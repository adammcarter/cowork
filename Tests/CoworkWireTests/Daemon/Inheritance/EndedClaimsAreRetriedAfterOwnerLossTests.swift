//: @use-case:daemon.inheritance.ended_claims_are_retried_after_owner_loss
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

@Suite("daemon.inheritance.ended_claims_are_retried_after_owner_loss")
struct EndedClaimsAreRetriedAfterOwnerLossTests {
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
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    #expect(SystemProcessIdentity().startTime(of: process.pid) == birth)
    #expect(try await stage.records.read(record.id)?.completion == nil)
    #expect(await stage.output.read(.stdout, of: record.id).sealed == false)
    await claim.release()
    #expect(await turning(stage.clock, until: {
      await (try? stage.records.read(id))?.completion != nil
    }))
    #expect(SystemProcessIdentity().startTime(of: process.pid) == nil)
    #expect(await stage.output.read(.stdout, of: record.id).sealed)
    #expect(try await stage.records.read(record.id)?.ending == record.ending)
    await process.stop(gracePeriod: .zero)
    await stage.stop(running)
  }
}

//: @use-case:end daemon.inheritance.ended_claims_are_retried_after_owner_loss
