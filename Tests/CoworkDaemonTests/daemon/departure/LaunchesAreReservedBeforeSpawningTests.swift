import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.departure.launches-are-reserved-before-spawning", .timeLimit(.minutes(1)))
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
    await first.greeted()
    await second.greeted()
    await first.ask(.start(stage.request(1), row: "c"))
    // The handle is made just before the launch waits to return it.
    try #require(await launches.until { $0.handles.count == 1 })
    await second.ask(.cancel(DaemonStage.id(1)))
    // Give an implementation that consumed the cancel with no handle every
    // chance to drop the reservation before the launch returns.
    #expect(await turnsQuietly(stage.clock, by: .seconds(1), laps: 24, parked: 1) {
      await rig.held.until { await rig.daemon.attachments.liveCount == 0 }
    })
    await gate.release()
    let handle = try #require(await launches.handles.first)
    try #require(await handle.until { $0.cancelled })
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
    await first.greeted()
    await second.greeted()
    await first.ask(.start(stage.request(1), row: "c"))
    try #require(await launches.until { $0.requests.count == 1 })
    await second.ask(.start(stage.request(1), row: "c"))
    try #require(await second.until { $0.greetings.count == 2 })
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
    // The stage's own acceptor, so letting go of the way in is journalled.
    let rig = DaemonRig(stage: stage, accepting: stage.acceptor, launchers: launches)
    let (task, departed) = rig.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    // The request is noted before the launch gate; the handle before the return gate.
    try #require(await launches.until {
      afterSpawning ? $0.handles.count == 1 : $0.requests.count == 1
    })
    #expect(await rig.daemon.attachments.liveCount == 1, "reservation precedes spawn")
    if retiring {
      await rig.daemon.attachments.retire(because: "test retirement")
    } else {
      await rig.signals.deliverStop()
      await stage.journal.reached("release")
      #expect(await stage.acceptor.releases > 0)
    }
    #expect(await Self.staysWhileTheLaunchIsHeld(stage, departed: departed, retiring: retiring))
    await gate.release()
    try #require(await launches.until { $0.handles.count == 1 })
    let handle = try #require(await launches.handles.first)
    if retiring {
      #expect(await handle.cancelled == false)
      await handle.finish()
      #expect(await ticking(stage.clock, by: .seconds(60)) {
        await departed.until { $0.hasGone }
      })
      #expect(await task.value == .retired("test retirement"))
    } else {
      // Stopping, the watch has handed departure to the stop and parks no
      // more; the stop's own order is the proof: the launch it waited for is
      // cancelled before it leaves.
      #expect(await finishesFirst {
        _ = await handle.until { $0.cancelled }
      } before: {
        await Self.departure(departed, leaving: handle)
      })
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
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "missing"))
    try #require(await launches.until { $0.requests.count == 1 })
    #expect(await rig.daemon.attachments.liveCount == 1)
    await gate.release()
    // The refusal is said to the session after the reservation is let go.
    try #require(await session.until { $0.greetings.count == 2 })
    #expect(await rig.daemon.attachments.liveCount == 0)
    await rig.stop(task)
    await session.hangUp()
  }
  // @use-case:end daemon.departure.launches-are-reserved-before-spawning#unit-tests.a-refused-launch-releases-its-reservation
}

private extension LaunchesAreReservedBeforeSpawningTests {
  /// Returns once the daemon has gone with the launch it reserved still
  /// uncancelled. A departure after the cancel is no answer, so this then
  /// waits on until it is cancelled; what is read is the state at the
  /// departure, not which wake-up arrived first.
  static func departure(_ departed: Departed, leaving handle: MockControlledLaunch) async {
    _ = await departed.until { $0.hasGone }
    guard await handle.cancelled else { return }
    _ = await departed.until { _ in false }
  }

  /// Retiring, the watch looks every second and parks again, so a day of laps
  /// and the park after it is where a departure would have been. Stopping, the
  /// watch wakes once, joins the stop and parks no more, so all there is to see
  /// is that it has not gone yet; the order once the gate opens is the proof.
  static func staysWhileTheLaunchIsHeld(
    _ stage: DaemonStage,
    departed: Departed,
    retiring: Bool,
  ) async -> Bool {
    guard retiring else {
      // One lap of the watch, which wakes to find the stop under way and
      // joins it rather than leaving on its own account.
      await stage.clock.advance(by: .seconds(1), onceParked: 1)
      return await departed.hasGone == false
    }
    return await turnsQuietly(stage.clock, by: .seconds(1), laps: 24, parked: 1) {
      await departed.until { $0.hasGone }
    }
  }
}
