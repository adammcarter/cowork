import CoworkRecords
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("registry.cross-process.disconnect-cancels-only-connection-waits")
struct DisconnectCancelsOnlyConnectionWaitsTests {
  // @use-case:registry.cross-process.disconnect-cancels-only-connection-waits#unit-tests.other-connection-and-worker-survive
  @Test func `other connection and worker survive`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let leaving = await rig.attach()
    let staying = await rig.attach()
    await leaving.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.spawner.handles.count == 1 })
    for session in [leaving, staying] {
      await session.ask(.wait(request: "r", id: DaemonStage.id(1).value, milliseconds: 60000))
    }
    #expect(await eventually { await rig.daemon.waits.parkedCount == 2 })
    await leaving.hangUp()
    await leaving.hangUp()
    #expect(await eventually { await leaving.closes == 1 })
    #expect(await rig.daemon.waits.parkedCount == 1)
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending == nil)
    #expect(await staying.answers.isEmpty)
    await stage.finish(0)
    if case .waited(.ended) = await staying.answer(for: "r")?.result {
      // The named result is the assertion.
    } else {
      Issue.record("Other connection lost its wait")
    }
    #expect(await leaving.answers.isEmpty)
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.disconnect-cancels-only-connection-waits#unit-tests.other-connection-and-worker-survive

  // @use-case:registry.cross-process.disconnect-cancels-only-connection-waits#unit-tests.repeated-disconnects
  @Test(.soak) func `repeated disconnects`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let ready = await rig.attach()
    #expect(await eventually { await ready.greeting != nil })
    let id = DaemonStage.id(1)
    try await stage.records.create(WaitStage.record(id))
    for index in 0 ..< 100 {
      let session = await rig.attach()
      await session.ask(.wait(request: "\(index)", id: id.value, milliseconds: 60000))
      #expect(await eventually { await rig.daemon.waits.parkedCount == 1 })
      await session.hangUp()
      #expect(await eventually { await session.closes == 1 })
      #expect(await eventually { await rig.daemon.waits.parkedCount == 0 })
      #expect(await session.answers.isEmpty)
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.disconnect-cancels-only-connection-waits#unit-tests.repeated-disconnects

  // @use-case:registry.cross-process.disconnect-cancels-only-connection-waits#unit-tests.held-lookup-cannot-hold-teardown
  @Test(arguments: [
    false,
    true,
  ]) func `held lookup cannot hold teardown`(_ waiting: Bool) async throws {
    let stage = try DaemonStage()
    let held = MockHeldStorage()
    let rig = DaemonRig(stage: stage, records: held)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    let id = DaemonStage.id(1)
    try await held.create(WaitStage.record(id))
    await held.hold("read")
    await session.ask(waiting ? .wait(request: "r", id: id.value, milliseconds: 60000)
      : .status(request: "r", id: id.value))
    #expect(await eventually { await held.isHolding })
    await session.hangUp()
    #expect(await eventually { await session.closes == 1 })
    #expect(await rig.daemon.waits.parkedCount == 0)
    #expect(await session.answers.isEmpty)
    // Release only AFTER the teardown assertion, including on the red run.
    await held.release()
    #expect(await eventually { await session.closes == 1 })
    #expect(await session.answers.isEmpty)
    await rig.stop(task)
  }
  // @use-case:end registry.cross-process.disconnect-cancels-only-connection-waits#unit-tests.held-lookup-cannot-hold-teardown
}
