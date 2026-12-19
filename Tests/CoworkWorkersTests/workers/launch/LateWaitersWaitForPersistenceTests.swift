import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.late-waiters-wait-for-persistence", .timeLimit(.minutes(1)))
struct LateWaitersWaitForPersistenceTests {
  // @use-case:workers.launch.late-waiters-wait-for-persistence#unit-tests.a-waiter-arriving-during-persistence-remains-suspended
  @Test(arguments: ["end", "seal"])
  func `a waiter arriving during persistence remains suspended`(operation: String) async throws {
    let store = MockHeldStorage()
    let watcher = MockSettlementProbe()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    await store.hold(operation)
    let parked = Tally()
    let settler = Settler(
      id: id,
      records: store,
      output: store,
      files: MemoryLaunchFiles(),
      watching: watcher,
      waiterParked: { parked.add("parked") },
    )
    let ending = Ending(state: .succeeded, at: Date())
    let settling = Task { await settler.settle(ending) }
    try #require(await store.until { $0.isHolding })
    let observed = Observed<Ending>()
    let waiting = Task { try await observed.put(settler.settled()) }
    let answeredEarly = await finishesFirst {
      await observed.until { $0.value != nil }
    } before: {
      await parked.reach("parked", 1)
    }
    #expect(!answeredEarly, "late waiter must not read an in-flight cached ending")
    #expect(await observed.value == nil)
    #expect(await watcher.endings.isEmpty)
    await store.release()
    await settling.value
    try await waiting.value
    #expect(await observed.value == ending)
    #expect(await store.records.read(id)?.ending == ending)
    #expect(await store.output.read(.stdout, of: id).sealed)
  }
  // @use-case:end workers.launch.late-waiters-wait-for-persistence#unit-tests.a-waiter-arriving-during-persistence-remains-suspended
}
