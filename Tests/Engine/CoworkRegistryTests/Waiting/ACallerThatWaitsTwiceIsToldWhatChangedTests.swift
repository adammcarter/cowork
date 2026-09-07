//: @use-case:registry.waiting.a_caller_that_waits_twice_is_told_what_changed
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// A caller that waits twice is owed the difference between the two calls.
/// Emitting a byte-identical reply the second time would be cowork failing to
/// use a fact it had just acquired: one bound running out is a hope confirmed
/// once, and the second is the fact that this worker is outlasting the calls
/// asking about it.
@Suite("registry.waiting.a_caller_that_waits_twice_is_told_what_changed")
struct ACallerThatWaitsTwiceIsToldWhatChangedTests {
  @Test func `a second bound that elapses is not a repeat of the first`() async {
    let stage = WaitStage()
    let id = await stage.started()

    let first = await stage.elapse(id, bound: .seconds(5))
    let second = await stage.elapse(id, bound: .seconds(5))

    #expect(first == .boundElapsed(after: .seconds(5), waitsRunOut: 1))
    #expect(second == .boundElapsed(after: .seconds(5), waitsRunOut: 2))
    #expect(first != second, "the second call establishes something the first did not")
  }

  @Test func `the count goes on rising for as long as the work outlasts the calls`() async {
    let stage = WaitStage()
    let id = await stage.started()

    for expected in 1 ... 5 {
      #expect(await stage.elapse(id, bound: .seconds(2))
        == .boundElapsed(after: .seconds(2), waitsRunOut: expected))
    }
  }

  @Test func `an answer the ending released carries the ending alone`() async {
    let stage = WaitStage()
    let id = await stage.started()
    _ = await stage.elapse(id, bound: .seconds(5))

    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))

    guard case let .ended(ending) = await waited else {
      Issue.record("the ending released this one, so the answer is the ending")
      return
    }
    #expect(ending.state == .succeeded)
  }

  @Test func `the count is per dispatch`() async {
    let stage = WaitStage()
    let mine = await stage.started(seed: 1)
    let theirs = await stage.started(seed: 2)

    _ = await stage.elapse(mine, bound: .seconds(5))
    _ = await stage.elapse(mine, bound: .seconds(5))

    #expect(await stage.elapse(theirs, bound: .seconds(5))
      == .boundElapsed(after: .seconds(5), waitsRunOut: 1))
    #expect(await stage.elapse(mine, bound: .seconds(5))
      == .boundElapsed(after: .seconds(5), waitsRunOut: 3))
  }
}

//: @use-case:end registry.waiting.a_caller_that_waits_twice_is_told_what_changed
