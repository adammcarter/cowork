import CoworkRecords
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("registry.cross-process.wait-bounds-survive-daemon-drain")
struct WaitBoundsSurviveDaemonDrainTests {
  // @use-case:registry.cross-process.wait-bounds-survive-daemon-drain#unit-tests.bound-during-held-drain
  @Test func `bound during held drain`() async throws {
    let stage = try DaemonStage()
    let held = MockHeldStorage()
    let cancellation = Suspension()
    let launches = MockControlledLaunchers(records: held, cancellation: cancellation)
    let rig = DaemonRig(stage: stage, records: held, launchers: launches)
    let (task, departed) = rig.start()
    let session = await rig.attach()
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await launches.handles.count == 1 })
    await session.ask(.wait(request: "bound", id: DaemonStage.id(1).value, milliseconds: 500))
    #expect(await eventually { await rig.daemon.waits.parkedCount == 1 })
    await rig.signals.deliverStop()
    #expect(await eventually { await held.read(DaemonStage.id(1))?.ending != nil })
    stage.clock.advance(by: .seconds(1))
    if case let .waited(.boundElapsed(after, count)) = await session.answer(for: "bound")?.result {
      #expect(after == .milliseconds(500))
      #expect(count == 1)
    } else {
      Issue.record("Wait clock stopped during drain")
    }
    #expect(await departed.departure == nil)
    await session.ask(.wait(request: "zero", id: DaemonStage.id(1).value, milliseconds: 0))
    if case .waited(.boundElapsed(after: .zero, waitsRunOut: 2)) = await session
      .answer(for: "zero")?.result
    {
      // The named result is the assertion.
    } else {
      Issue.record("Drain ending was mistaken for Completion")
    }
    await session.hangUp()
    #expect(await eventually { await rig.daemon.waits.parkedCount == 0 })
    await cancellation.release()
    _ = await task.value
  }

  // @use-case:end registry.cross-process.wait-bounds-survive-daemon-drain#unit-tests.bound-during-held-drain

  // @use-case:registry.cross-process.wait-bounds-survive-daemon-drain#unit-tests.many-connection-deadlines
  @Test(.soak) func `many connection deadlines`() async throws {
    let stage = try DaemonStage()
    let held = MockHeldStorage()
    let cancellation = Suspension()
    let rig = DaemonRig(
      stage: stage,
      records: held,
      launchers: MockControlledLaunchers(records: held, cancellation: cancellation),
    )
    let (task, departed) = rig.start()
    let launching = await rig.attach()
    await launching.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await held.read(DaemonStage.id(1)) != nil })
    var sessions: [MemorySession] = []
    for _ in 0 ..< 100 {
      let session = await rig.attach()
      sessions.append(session)
      await session.ask(.wait(request: "r", id: DaemonStage.id(1).value, milliseconds: 500))
    }
    #expect(await eventually { await rig.daemon.waits.parkedCount == 100 })
    await rig.signals.deliverStop()
    #expect(await eventually { await cancellation.entered })
    stage.clock.advance(by: .seconds(1))
    var counts: Set<Int> = []
    for session in sessions {
      if case let .waited(.boundElapsed(after, count)) = await session.answer(for: "r")?.result {
        #expect(after == .milliseconds(500))
        counts.insert(count)
      } else {
        Issue.record("A drain deadline was suspended")
      }
    }
    #expect(counts == Set(1 ... 100))
    #expect(await departed.departure == nil)
    await cancellation.release()
    _ = await task.value
    #expect(await rig.daemon.waits.parkedCount == 0)
  }
  // @use-case:end registry.cross-process.wait-bounds-survive-daemon-drain#unit-tests.many-connection-deadlines
}
