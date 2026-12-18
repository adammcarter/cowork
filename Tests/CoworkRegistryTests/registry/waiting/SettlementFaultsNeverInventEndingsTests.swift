import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("registry.waiting.settlement-faults-never-invent-endings", .timeLimit(.minutes(1)))
struct SettlementFaultsNeverInventEndingsTests {
  // @use-case:registry.waiting.settlement-faults-never-invent-endings#unit-tests.a-waiter-during-sealing-receives-a-seal-fault-rather-than-an-early-ending
  @Test func `a waiter during sealing receives a seal fault rather than an early ending`(
  ) async throws {
    let store = MockHeldStorage()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    await store.hold("seal")
    await store.fail(seal: true)
    let rereads = ManualClock()
    let waits = Waits(records: store, clock: ManualClock(), rereading: rereads)
    let settler = Settler(
      id: id,
      records: store,
      output: store,
      files: MemoryLaunchFiles(),
      watching: waits,
    )
    let settling = Task { await settler.settle(Ending(state: .succeeded, at: Date())) }
    #expect(await store.until { $0.isHolding })
    let answer = Observed<Waited>()
    let waiting = Task { await answer.put(waits.wait(for: id, bound: .seconds(5))) }
    // The watch starts only once the wait's own read has left it parked, and
    // each lap re-reads before it sleeps again: a sleeper on the dial means
    // the read before it is done. A read that released the waiter starts no
    // watch, so the answer is raced against that sleep rather than waited out.
    _ = await finishesFirst {
      await answer.until { $0.value != nil }
    } before: {
      await rereads.parked(atLeast: 1)
    }
    #expect(
      await waits.parkedCount == 1,
      "the wait's own read finds a recorded ending, which is not yet a completed seal",
    )
    rereads.advance(by: .milliseconds(25))
    _ = await finishesFirst {
      await answer.until { $0.value != nil }
    } before: {
      await rereads.parked(atLeast: 1)
    }
    #expect(await waits.parkedCount == 1, "nor does the watch's next read of the ledger")
    await store.release()
    await settling.value
    await waiting.value
    let expected = Waited.settlementFault(.output(.unwritable(id, "seal refused")))
    #expect(await answer.value == expected)
    #expect(await waits.wait(for: id, bound: .zero) == expected)
  }

  // @use-case:end registry.waiting.settlement-faults-never-invent-endings#unit-tests.a-waiter-during-sealing-receives-a-seal-fault-rather-than-an-early-ending

  // @use-case:registry.waiting.settlement-faults-never-invent-endings#unit-tests.a-notification-cannot-substitute-an-unwritten-ending
  @Test func `a notification cannot substitute an unwritten ending`() async throws {
    let store = MemoryRecordStore()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    let clock = ManualClock()
    let waits = Waits(records: store, clock: clock)
    let pending = Task { await waits.wait(for: id, bound: .seconds(5)) }
    await clock.parked(atLeast: 1)
    let unwritten = Ending(state: .succeeded, at: Date())
    await waits.settled(id, with: unwritten)
    let result = await pending.value
    #expect(result != .ended(unwritten), "only the ledger can supply a successful ending")
    #expect(await waits.wait(for: id, bound: .zero) == result, "current and later waits agree")
    #expect(await store.read(id)?.ending == nil)
  }

  // @use-case:end registry.waiting.settlement-faults-never-invent-endings#unit-tests.a-notification-cannot-substitute-an-unwritten-ending

  // @use-case:registry.waiting.settlement-faults-never-invent-endings#unit-tests.a-persisted-seal-fault-survives-a-fresh-registry
  @Test func `a persisted seal fault survives A fresh registry`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let failing = MockHeldStorage()
    let id = WaitStage.mint()
    try await records.create(WaitStage.record(id))
    await failing.fail(seal: true)
    let predecessor = Waits(records: records)
    let settler = Settler(
      id: id,
      records: records,
      output: failing,
      files: MemoryLaunchFiles(),
      watching: predecessor,
    )
    await settler.settle(Ending(state: .succeeded, at: Date()))
    let persisted = try #require(try await records.read(id)?.settlementFault)
    let fresh = Waits(records: FileRecordStore(root: root.url))
    #expect(await fresh.wait(for: id, bound: .zero) == .settlementFault(.persisted(persisted)))
    #expect(try await records.read(id)?.completion == nil)
    // A successful successor supersedes even the predecessor's cached fault.
    try await records.complete(id, with: Completion(at: Date(), processObserved: true))
    let ending = try #require(try await records.read(id)?.ending)
    #expect(await fresh.wait(for: id, bound: .zero) == .ended(ending))
    #expect(await predecessor.wait(for: id, bound: .zero) == .ended(ending))
  }
  // @use-case:end registry.waiting.settlement-faults-never-invent-endings#unit-tests.a-persisted-seal-fault-survives-a-fresh-registry
}
