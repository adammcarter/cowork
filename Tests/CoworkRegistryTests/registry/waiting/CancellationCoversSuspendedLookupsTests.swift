import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.waiting.cancellation-covers-suspended-lookups", .timeLimit(.minutes(1)))
struct CancellationCoversSuspendedLookupsTests {
  // @use-case:registry.waiting.cancellation-covers-suspended-lookups#unit-tests.the-caller-returns-while-its-lookup-is-still-held
  @Test(arguments: ["read", "question"])
  func `the caller returns while its lookup is still held`(operation: String) async throws {
    let store = MockHeldStorage()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    let questions = MockHeldQuestions()
    let clock = ManualClock()
    if operation == "read" {
      await store.hold("read")
    }
    let waits = Waits(
      records: store,
      questions: operation == "question" ? questions : NoQuestions(),
      clock: clock,
    )
    let answer = Observed<Waited>()
    let pending = Task { await answer.put(waits.wait(for: id, bound: .seconds(5))) }
    if operation == "read" {
      #expect(await store.until { $0.isHolding })
    } else {
      #expect(await questions.until { $0.isHolding })
    }
    pending.cancel()
    await pending.value
    #expect(await answer.value == .gaveUp)
    await store.release()
    await questions.release()
    pending.cancel()
    clock.advance(by: .seconds(10))
    #expect(await waits.parkedCount == 0)
    #expect(await store.records.read(id)?.ending == nil)
  }
  // @use-case:end registry.waiting.cancellation-covers-suspended-lookups#unit-tests.the-caller-returns-while-its-lookup-is-still-held
}
