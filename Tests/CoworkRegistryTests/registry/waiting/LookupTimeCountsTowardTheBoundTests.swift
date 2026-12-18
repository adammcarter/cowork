import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.waiting.lookup-time-counts-toward-the-bound", .timeLimit(.minutes(1)))
struct LookupTimeCountsTowardTheBoundTests {
  // @use-case:registry.waiting.lookup-time-counts-toward-the-bound#unit-tests.the-caller-returns-while-its-lookup-is-still-held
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
    await clock.advance(by: .seconds(30), onceParked: 1)
    await pending.value
    #expect(await answer.value == .boundElapsed(
      after: .seconds(5),
      waitsRunOut: 1,
    ))
    await store.release()
    await questions.release()
    pending.cancel()
    clock.advance(by: .seconds(10))
    #expect(await waits.parkedCount == 0)
    #expect(await store.records.read(id)?.ending == nil)
  }
  // @use-case:end registry.waiting.lookup-time-counts-toward-the-bound#unit-tests.the-caller-returns-while-its-lookup-is-still-held
}
