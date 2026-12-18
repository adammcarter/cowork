import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.late-waiters-wait-for-persistence")
struct LateWaitersWaitForPersistenceTests {
  // @use-case:workers.launch.late-waiters-wait-for-persistence#unit-tests.a-waiter-arriving-during-persistence-remains-suspended
  @Test(arguments: ["end", "seal"])
  func `a waiter arriving during persistence remains suspended`(operation: String) async throws {
    let store = MockHeldStorage()
    let watcher = MockSettlementProbe()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    await store.hold(operation)
    let settler = Settler(
      id: id,
      records: store,
      output: store,
      files: MemoryLaunchFiles(),
      watching: watcher,
    )
    let ending = Ending(state: .succeeded, at: Date())
    let settling = Task { await settler.settle(ending) }
    #expect(await eventually { await store.isHolding })
    let observed = Observed<Ending>()
    let waiting = Task { try await observed.put(settler.settled()) }
    try await Task.sleep(for: .milliseconds(50))
    #expect(await observed.value == nil, "late waiter must not read an in-flight cached ending")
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
