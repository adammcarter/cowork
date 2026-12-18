import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("registry.cross-process.daemon-settlement-releases-remote-waits", .timeLimit(.minutes(1)))
struct DaemonSettlementReleasesRemoteWaitsTests {
  // @use-case:registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.launch-settles-parked-wait
  @Test func `launch settles parked wait`() async throws {
    let stage = try DaemonStage()
    let gated = MockGatedRecords(stage.records)
    let rig = DaemonRig(stage: stage, records: gated)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    await gated.shut(DaemonStage.id(1))
    await session.ask(.wait(request: "wait", id: DaemonStage.id(1).value, milliseconds: 60000))
    try #require(await gated.until { $0.arrived == 1 })
    #expect(await rig.daemon.waits.parkedCount == 1)
    await gated.open()
    #expect(await session.answers.isEmpty)
    await stage.finish(0)
    if case let .waited(.ended(ending)) = await session.answer(for: "wait")?.result {
      let record = try await stage.records.read(DaemonStage.id(1))
      #expect(record?.completion != nil)
      #expect(record?.ending == ending)
    } else {
      Issue.record("No durable settlement answer")
    }
    #expect(await rig.daemon.waits.parkedCount == 0)
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.launch-settles-parked-wait

  // @use-case:registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.settlement-during-held-lookup
  @Test(arguments: DispatchState.allCases.filter(\.isEnding))
  func `settlement during held lookup`(_ state: DispatchState) async throws {
    let stage = try DaemonStage()
    let held = MockHeldStorage()
    let rig = DaemonRig(stage: stage, records: held)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    let id = DaemonStage.id(1)
    try await held.create(WaitStage.record(id))
    await held.hold("read")
    await session.ask(.wait(request: "r", id: id.value, milliseconds: 60000))
    try #require(await held.until { $0.isHolding })
    let ending = Ending(state: state, at: Date())
    try await held.end(id, with: ending)
    try await held.complete(id, with: Completion(at: Date(), processObserved: true))
    await rig.daemon.waits.settled(id, with: ending)
    if case let .waited(.ended(actual)) = await session.answer(for: "r")?.result {
      #expect(actual == ending)
    } else {
      Issue.record("Settlement lost the registration race")
    }
    await held.release()
    #expect(await session.answers.count == 1)
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.settlement-during-held-lookup

  // @use-case:registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.repeated-settlement-races
  @Test(.soak) func `repeated settlement races`() async throws {
    for _ in 0 ..< 100 {
      try await `settlement during held lookup`(.succeeded)
    }
  }

  // @use-case:end registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.repeated-settlement-races

  // @use-case:registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.zero-bound-observations
  @Test(arguments: [
    0,
    1,
    2,
    3,
  ]) func `zero bound observations`(_ variant: Int) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    let id = DaemonStage.id(1)
    if variant > 0 {
      var record = WaitStage.record(id)
      record.ending = Ending(state: .succeeded, at: Date())
      if variant == 2 {
        record.completion = Completion(at: Date(), processObserved: true)
      }
      if variant == 3 {
        record.settlementFault = "seal failure"
      }
      try await stage.records.create(record)
    }
    await session.ask(.wait(request: "r", id: id.value, milliseconds: 0))
    let result = await session.answer(for: "r")?.result
    switch (variant, result) {
    case (0, .waited(.noSuchDispatch(id))): break
    case (1, .waited(.boundElapsed(after: .zero, waitsRunOut: 1))): break
    case (2, .waited(.ended)): break
    case let (3, .failed(said))
      where said.word.kind == .fault && said.word.text.hasPrefix("settlement."):
      #expect(await rig.failures.lines.contains { $0.contains("seal failure") })
    default: Issue.record("Wrong completion observation: \(String(describing: result))")
    }
    await rig.stop(task)
  }
  // @use-case:end registry.cross-process.daemon-settlement-releases-remote-waits#unit-tests.zero-bound-observations
}
