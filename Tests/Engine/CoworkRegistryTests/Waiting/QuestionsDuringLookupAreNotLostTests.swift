//: @use-case:registry.waiting.questions_during_lookup_are_not_lost
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.waiting.questions_during_lookup_are_not_lost")
struct QuestionsDuringLookupAreNotLostTests {
  @Test func `the only question notification during lookup wakes the caller`() async throws {
    let store = MemoryRecordStore()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    let questions = HeldQuestions()
    let clock = ManualClock()
    let waits = Waits(records: store, questions: questions, clock: clock)
    let answer = Observed<Waited>()
    let pending = Task { await answer.put(waits.wait(for: id, bound: .seconds(5))) }
    #expect(await eventually { await questions.isHolding })
    let question = Question(number: 7, text: "Which branch?")
    await questions.publish(question)
    await waits.asked(id, question)
    await questions.release()
    #expect(await eventually(within: .milliseconds(100)) {
      await answer.value == .askedItsCaller(question)
    })
    pending.cancel()
    clock.advance(by: .seconds(10))
    await pending.value
  }
}

//: @use-case:end registry.waiting.questions_during_lookup_are_not_lost
