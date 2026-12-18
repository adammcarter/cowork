import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.departure.launches-are-reserved-before-spawning")
struct LaunchesAreReservedBeforeSpawningTests {
  // @use-case:daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-reconnect-can-cancel-a-launch-whose-handle-has-not-returned
  @Test func `a reconnect can cancel a launch whose handle has not returned`() async throws {
    let stage = try DaemonStage()
    let gate = Suspension()
    let launches = MockControlledLaunchers(records: stage.records, returnGate: gate)
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (task, _) = rig.start()
    let first = await rig.attach()
    let second = await rig.attach()
    #expect(await eventually { await first.greeting != nil })
    #expect(await eventually { await second.greeting != nil })
    await first.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await gate.entered })
    await second.ask(.cancel(DaemonStage.id(1)))
    // Let the old implementation consume cancel while it still has no handle.
    #expect(await eventually(within: .milliseconds(100)) {
      await rig.daemon.attachments.liveCount == 0
    } == false)
    await gate.release()
    let handle = try #require(await launches.handles.first)
    #expect(await eventually { await handle.cancelled })
    await rig.stop(task)
    await first.hangUp()
    await second.hangUp()
  }

  // @use-case:end daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-reconnect-can-cancel-a-launch-whose-handle-has-not-returned

  // @use-case:daemon.departure.launches-are-reserved-before-spawning#unit-tests.repeat-both-departure-interleavings
  @Test(.soak, arguments: 0 ..< 20)
  func `repeat both departure interleavings`(iteration: Int) async throws {
    try await `a suspended launch belongs to departure`(
      retiring: iteration.isMultiple(of: 2),
      afterSpawning: iteration.isMultiple(of: 3),
    )
  }

  // @use-case:end daemon.departure.launches-are-reserved-before-spawning#unit-tests.repeat-both-departure-interleavings

  // @use-case:daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-duplicate-reservation-cannot-replace-the-original-worker
  @Test func `a duplicate reservation cannot replace the original worker`() async throws {
    let stage = try DaemonStage()
    let gate = Suspension()
    let launches = MockControlledLaunchers(records: stage.records, launchGate: gate)
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (task, _) = rig.start()
    let first = await rig.attach()
    let second = await rig.attach()
    #expect(await eventually { await first.greeting != nil })
    #expect(await eventually { await second.greeting != nil })
    await first.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await gate.entered })
    await second.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await second.greetings.count == 2 })
    #expect(await second.greeting?.plainWords
      .contains("launch refused: dispatch.already_held") == true)
    #expect(await rig.daemon.attachments.liveCount == 1)
    await gate.release()
    await rig.stop(task)
    #expect(await launches.handles.count == 1)
    await first.hangUp()
    await second.hangUp()
  }

  // @use-case:end daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-duplicate-reservation-cannot-replace-the-original-worker

  // @use-case:daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-suspended-launch-belongs-to-departure
  @Test(arguments: [false, true], [false, true])
  func `a suspended launch belongs to departure`(retiring: Bool, afterSpawning: Bool) async throws {
    let stage = try DaemonStage()
    let launchGate = Suspension(open: afterSpawning)
    let returnGate = Suspension(open: !afterSpawning)
    let gate = afterSpawning ? returnGate : launchGate
    let launches = MockControlledLaunchers(
      records: stage.records,
      launchGate: launchGate,
      returnGate: returnGate,
    )
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (task, departed) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await gate.entered })
    #expect(await rig.daemon.attachments.liveCount == 1, "reservation precedes spawn")
    if retiring {
      await rig.daemon.attachments.retire(because: "test retirement")
    } else {
      await rig.signals.deliverStop()
      #expect(await eventually { await rig.acceptor.releases > 0 })
    }
    stage.clock.advance(by: .seconds(2))
    #expect(await eventually(within: .milliseconds(100)) { await departed.hasGone } == false)
    await gate.release()
    #expect(await eventually { await launches.handles.count == 1 })
    let handle = try #require(await launches.handles.first)
    if retiring {
      #expect(await handle.cancelled == false)
      await handle.finish()
      #expect(await turning(stage.clock, until: { await departed.hasGone }))
      #expect(await task.value == .retired("test retirement"))
    } else {
      #expect(await eventually { await handle.cancelled })
    }
    await rig.stop(task)
    await session.hangUp()
  }

  // @use-case:end daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-suspended-launch-belongs-to-departure

  // @use-case:daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-refused-launch-releases-its-reservation
  @Test func `a refused launch releases its reservation`() async throws {
    let stage = try DaemonStage()
    let gate = Suspension()
    let launches = MockControlledLaunchers(records: stage.records, launchGate: gate, refuses: true)
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "missing"))
    #expect(await eventually { await gate.entered })
    #expect(await rig.daemon.attachments.liveCount == 1)
    await gate.release()
    #expect(await eventually { await rig.daemon.attachments.liveCount == 0 })
    await rig.stop(task)
    await session.hangUp()
  }
  // @use-case:end daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-refused-launch-releases-its-reservation
}
