import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("registry.cross-process.connections-share-one-dispatch-wait", .timeLimit(.minutes(1)))
struct ConnectionsShareOneDispatchWaitTests {
  // @use-case:registry.cross-process.connections-share-one-dispatch-wait#unit-tests.shared-settlement
  @Test func `shared settlement`() async throws {
    try await prove(connections: 3, each: 2)
  }

  // @use-case:end registry.cross-process.connections-share-one-dispatch-wait#unit-tests.shared-settlement

  // @use-case:registry.cross-process.connections-share-one-dispatch-wait#unit-tests.thousand-waiters
  @Test(.soak) func `thousand waiters`() async throws {
    try await prove(connections: 50, each: 20)
  }
  // @use-case:end registry.cross-process.connections-share-one-dispatch-wait#unit-tests.thousand-waiters
}

private extension ConnectionsShareOneDispatchWaitTests {
  func prove(connections: Int, each: Int) async throws {
    let stage = try DaemonStage()
    let gated = MockGatedRecords(stage.records)
    let rig = DaemonRig(stage: stage, records: gated)
    let (task, _) = rig.start()
    var sessions: [MemorySession] = []
    for _ in 0 ..< connections {
      await sessions.append(rig.attach())
    }
    let first = try #require(sessions.first)
    await first.greeted()
    let id = DaemonStage.id(1)
    try await stage.records.create(WaitStage.record(id))
    let before = ThreadCount.current
    await gated.shut(id)
    for session in sessions {
      for index in 0 ..< each {
        await session.ask(.wait(request: "\(index)", id: id.value, milliseconds: 60000))
      }
    }
    // Every wait reads its record only once it is parked, so all of them
    // standing at the gate means all of them are parked.
    try #require(await gated.until { $0.arrived == connections * each })
    #expect(await rig.daemon.waits.parkedCount == connections * each)
    let parked = ThreadCount.current
    await gated.open()
    #expect(parked - before < 128)
    let unrelated = DaemonStage.id(2)
    let ending = Ending(state: .succeeded, at: Date())
    try await stage.records.create(WaitStage.record(unrelated))
    try await stage.records.end(unrelated, with: ending)
    try await stage.records.complete(unrelated, with: Completion(at: Date(), processObserved: true))
    await rig.daemon.waits.settled(unrelated, with: ending)
    #expect(await rig.daemon.waits.parkedCount == connections * each)
    try await stage.records.end(id, with: ending)
    try await stage.records.complete(id, with: Completion(at: Date(), processObserved: true))
    await rig.daemon.waits.settled(id, with: ending)
    await assertReplies(sessions, each: each, ending: ending)
    #expect(await rig.daemon.waits.parkedCount == 0)
    for session in sessions {
      await session.closed()
      #expect(await session.closes == 1)
    }
    await assertReconnectSees(ending, of: id, through: rig)
    let after = ThreadCount.current
    print(
      "registry wait threads: before=\(before) parked=\(parked) after=\(after)"
        + " waits=\(connections * each)",
    )
    await rig.stop(task)
  }

  func assertReconnectSees(_ ending: Ending, of id: DispatchID, through rig: DaemonRig) async {
    let reconnect = await rig.attach()
    await reconnect.ask(.wait(request: "reconnect", id: id.value, milliseconds: 0))
    if case let .waited(.ended(actual)) = await reconnect.answer(for: "reconnect")?.result {
      #expect(actual == ending)
    } else {
      Issue.record("Reconnect did not see completion")
    }
  }

  func assertReplies(_ sessions: [MemorySession], each: Int, ending: Ending) async {
    for session in sessions {
      await session.answered(each)
      #expect(await session.answers.count == each)
      #expect(await Set(session.answers.map(\.request)).count == each)
      for answer in await session.answers {
        if case let .waited(.ended(actual)) = answer.result {
          #expect(actual == ending)
        } else {
          Issue.record("Settlement was not shared")
        }
      }
      await session.hangUp()
    }
  }
}
