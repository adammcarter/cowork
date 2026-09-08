//: @use-case:daemon.inheritance.skipped_claims_are_retried
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

@Suite("daemon.inheritance.skipped_claims_are_retried")
struct SkippedClaimsAreRetriedTests {
  @Test(arguments: [false, true])
  func `the watch recovers a released claim only if its latest record is running`(
    _ ended: Bool,
  ) async throws {
    let stage = try DaemonStage()
    let id = DaemonStage.id(1)
    try await stage.records.create(stage.leftRunning(1))
    let predecessor = try await stage.lock.takeOwnership(at: "/records/.draining/\(id.value)")
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let first = await rig.attach()
    #expect(await eventually { await first.greeting != nil })
    #expect(await rig.daemon.attachments.liveCount == 0)
    #expect(await eventually { stage.clock.sleeping > 0 })
    stage.clock.advance(by: .seconds(1))
    #expect(await eventually { stage.clock.sleeping > 0 })
    #expect(await rig.daemon.attachments.liveCount == 0)
    if ended {
      try await stage.records.end(id, with: Ending(state: .succeeded, at: Date()))
    }
    await predecessor.release()
    stage.clock.advance(by: .seconds(1))
    #expect(await eventually { stage.clock.sleeping > 0 })
    #expect(await rig.daemon.attachments.liveCount == (ended ? 0 : 1))
    let again = await rig.attach()
    #expect(await eventually { await again.greeting != nil })
    #expect(await again.greeting == .serving(notes: [], resuming: ended ? [] : [id]))
    await rig.stop(task)
    #expect(try await stage.records.read(id)?.ending != nil)
  }
}

//: @use-case:end daemon.inheritance.skipped_claims_are_retried
