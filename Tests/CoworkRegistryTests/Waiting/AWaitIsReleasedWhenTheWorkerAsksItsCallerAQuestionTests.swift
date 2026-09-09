//: @use-case:registry.waiting.a_wait_is_released_when_the_worker_asks_its_caller_a_question
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// A worker that has stopped to ask its caller something is still `running` — it
/// holds its process and its context — so nothing about the record says anything
/// is wrong, and a wait that trusted the record alone would sleep to its ceiling
/// on work that was never going to move. The child waits for the parent and the
/// parent waits for the child: the deadlock with one extra step.
@Suite("registry.waiting.a_wait_is_released_when_the_worker_asks_its_caller_a_question")
struct AWaitIsReleasedWhenTheWorkerAsksItsCallerAQuestionTests {
  @Test func `a question outstanding before the wait begins answers it at once`() async {
    let stage = WaitStage()
    let id = await stage.started()
    let question = Question(number: 1, text: "Which branch should I land on?")
    await stage.questions.ask(question, of: id)

    #expect(await stage.waits.wait(for: id, bound: .seconds(3600))
      == .askedItsCaller(question))
    #expect(await stage.waits.parkedCount == 0)
    #expect(stage.clock.sleeping == 0, "a question outstanding turns no clock")
  }

  @Test func `a question arriving while a wait is parked releases it at once`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    let question = Question(number: 2, text: "Shall I force-push?")
    await stage.waits.asked(id, question)
    #expect(await waited == .askedItsCaller(question))
    #expect(await stage.waits.parkedCount == 0)
  }

  @Test func `the answer is not an ending and nothing is written`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.questions.ask(Question(number: 1, text: "?"), of: id)

    let waited = await stage.waits.wait(for: id, bound: .zero)
    if case .ended = waited {
      Issue.record("a worker with a question outstanding has not ended")
    }
    let record = await stage.records.read(id)
    #expect(record?.ending == nil, "asking a question ends nothing")
  }

  @Test func `a dispatch with no question outstanding waits as it always did`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    guard case .ended = await waited else {
      Issue.record("no question means the ending is what releases it")
      return
    }
  }

  @Test func `a question on one dispatch releases no waiter on another`() async {
    let stage = WaitStage()
    let mine = await stage.started(seed: 1)
    let theirs = await stage.started(seed: 2)
    async let waited = stage.waits.wait(for: theirs, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    await stage.waits.asked(mine, Question(number: 1, text: "not yours"))
    #expect(await stage.waits.parkedCount == 1)

    await stage.settle(theirs, stage.ending(.succeeded, exitStatus: 0))
    _ = await waited
  }

  @Test func `an ending wins over a question, because an ending is final`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    await stage.questions.ask(Question(number: 1, text: "too late"), of: id)

    guard case .ended = await stage.waits.wait(for: id, bound: .zero) else {
      Issue.record("a dispatch that has ended answers with its ending, question or no question")
      return
    }
  }
}

//: @use-case:end registry.waiting.a_wait_is_released_when_the_worker_asks_its_caller_a_question
