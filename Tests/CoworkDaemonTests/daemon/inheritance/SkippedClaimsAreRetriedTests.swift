import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.skipped-claims-are-retried")
struct SkippedClaimsAreRetriedTests {
  // @use-case:daemon.inheritance.skipped-claims-are-retried#unit-tests.the-watch-recovers-a-released-claim-until-its-latest-record-is-durably-completed
  @Test(arguments: [false, true])
  func `the watch recovers a released claim until its latest record is durably completed`(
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
    #expect(await turning(stage.clock, until: {
      await (try? stage.records.read(id))?.completion != nil
    }))
    #expect(await rig.daemon.attachments.liveCount == 0)
    let again = await rig.attach()
    #expect(await eventually { await again.greeting != nil })
    if case let .serving(notes, resuming) = await again.greeting {
      #expect(resuming.isEmpty)
      #expect(notes.contains { $0.contains(id.value) && $0.contains("unproven") })
    } else {
      Issue.record("reconciled legacy work is named in the greeting")
    }
    await rig.stop(task)
    #expect(try await stage.records.read(id)?.ending?.state == (ended ? .succeeded : .lost))
    #expect(try await stage.records.read(id)?.completion?.processObserved == false)
  }
  // @use-case:end daemon.inheritance.skipped-claims-are-retried#unit-tests.the-watch-recovers-a-released-claim-until-its-latest-record-is-durably-completed
}
