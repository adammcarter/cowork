import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.waiting.questions-during-lookup-are-not-lost", .timeLimit(.minutes(1)))
struct QuestionsDuringLookupAreNotLostTests {
  // @use-case:registry.waiting.questions-during-lookup-are-not-lost#unit-tests.the-only-question-notification-during-lookup-wakes-the-caller
  @Test func `the only question notification during lookup wakes the caller`() async throws {
    let store = MemoryRecordStore()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    let questions = MockHeldQuestions()
    let clock = ManualClock()
    let waits = Waits(records: store, questions: questions, clock: clock)
    let answer = Observed<Waited>()
    let pending = Task { await answer.put(waits.wait(for: id, bound: .seconds(5))) }
    #expect(await questions.until { $0.isHolding })
    let question = Question(number: 7, text: "Which branch?")
    await questions.publish(question)
    await waits.asked(id, question)
    await questions.release()
    await pending.value
    #expect(await answer.value == .askedItsCaller(question))
    pending.cancel()
    clock.advance(by: .seconds(10))
  }
  // @use-case:end registry.waiting.questions-during-lookup-are-not-lost#unit-tests.the-only-question-notification-during-lookup-wakes-the-caller
}
