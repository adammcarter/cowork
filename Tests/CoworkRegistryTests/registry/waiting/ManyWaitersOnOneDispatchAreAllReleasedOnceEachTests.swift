import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// One dispatch, many watchers. Every one of them is released by the single
/// settlement, and every one exactly once: a waiter missed is a caller hung
/// until its bound, and a waiter resumed twice is not a wrong answer but a dead
/// process — resuming a continuation twice traps.
@Suite("registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each")
struct ManyWaitersOnOneDispatchAreAllReleasedOnceEachTests {
  // @use-case:registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.ten-waiters-on-one-dispatch-are-all-released-by-one-ending
  @Test func `ten waiters on one dispatch are all released by one ending`() async {
    await allReleased(waiters: 10)
  }

  // @use-case:end registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.ten-waiters-on-one-dispatch-are-all-released-by-one-ending

  // @use-case:registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.a-thousand-waiters-on-one-dispatch-are-all-released-by-one-ending
  @Test(.soak) func `a thousand waiters on one dispatch are all released by one ending`() async {
    await allReleased(waiters: 1000)
  }

  // @use-case:end registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.a-thousand-waiters-on-one-dispatch-are-all-released-by-one-ending

  // @use-case:registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.an-ending-releases-nobody-waiting-on-another-dispatch
  @Test func `an ending releases nobody waiting on another dispatch`() async {
    let stage = WaitStage()
    let mine = await stage.started(seed: 1)
    let theirs = await stage.started(seed: 2)
    async let waited = stage.waits.wait(for: theirs, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    await stage.settle(mine, stage.ending(.succeeded, exitStatus: 0))
    #expect(await stage.waits.parkedCount == 1, "the other dispatch's waiter stays parked")

    await stage.settle(theirs, stage.ending(.succeeded, exitStatus: 0))
    guard case .ended = await waited else {
      Issue.record("its own ending releases it")
      return
    }
  }

  // @use-case:end registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.an-ending-releases-nobody-waiting-on-another-dispatch

  // @use-case:registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.a-second-settlement-releases-nobody-a-second-time
  @Test func `a second settlement releases nobody a second time`() async {
    /// Not a wrong answer if it happened — a trap. This passes by the process
    /// still being alive.
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    let ending = stage.ending(.succeeded, exitStatus: 0)
    await stage.settle(id, ending)
    _ = await waited
    await stage.waits.settled(id, with: ending)
    await stage.waits.settled(id, with: ending)
    #expect(await stage.waits.parkedCount == 0)
  }
  // @use-case:end registry.waiting.many-waiters-on-one-dispatch-are-all-released-once-each#unit-tests.a-second-settlement-releases-nobody-a-second-time
}

// MARK: - Helpers

private extension ManyWaitersOnOneDispatchAreAllReleasedOnceEachTests {
  /// Park `waiters` calls on one dispatch, settle it once, and account for every
  /// one of them: each returns exactly one answer and none is left behind.
  func allReleased(waiters: Int) async {
    let stage = WaitStage()
    let id = await stage.started()
    let parked = Task {
      await withTaskGroup(of: Waited.self) { group in
        for _ in 0 ..< waiters {
          group.addTask { await stage.waits.wait(for: id, bound: .seconds(3600)) }
        }
        var answers: [Waited] = []
        for await answer in group {
          answers.append(answer)
        }
        return answers
      }
    }
    #expect(await eventually(within: .seconds(30)) { await stage.waits.parkedCount == waiters })

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    let answers = await parked.value

    #expect(answers.count == waiters, "every waiter answered exactly once")
    #expect(answers.allSatisfy {
      if case .ended = $0 {
        true
      } else {
        false
      }
    })
    #expect(await stage.waits.parkedCount == 0, "nobody is left parked")
  }
}
