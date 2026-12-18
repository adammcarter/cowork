import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// A client that walks away from the request a wait is answering used to leave
/// cowork holding that wait until its own bound ran out — nothing lost, because
/// a wait touches nothing, but a slot held for a reader that will never read it.
/// Giving up gives the waiter back and does nothing else at all: no ending is
/// invented, no worker is signalled, and nobody else waiting is disturbed.
@Suite("registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else")
struct AWaitersOwnCancellationEndsItsWaitAndNothingElseTests {
  // @use-case:registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.cancelling-one-waiter-releases-that-one-and-leaves-the-others-parked
  @Test func `cancelling one waiter releases that one and leaves the others parked`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let staying = stage.waits.wait(for: id, bound: .seconds(3600))
    let leaving = Task { await stage.waits.wait(for: id, bound: .seconds(3600)) }
    #expect(await eventually { await stage.waits.parkedCount == 2 })

    leaving.cancel()
    #expect(await leaving.value == .gaveUp)
    #expect(await eventually { await stage.waits.parkedCount == 1 }, "the other stays parked")

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    guard case .ended = await staying else {
      Issue.record("the waiter that stayed is released by the settlement as if nothing happened")
      return
    }
  }

  // @use-case:end registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.cancelling-one-waiter-releases-that-one-and-leaves-the-others-parked

  // @use-case:registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.giving-up-writes-no-ending-and-stops-no-worker
  @Test func `giving up writes no ending and stops no worker`() async {
    let stage = WaitStage()
    let id = await stage.started()
    let leaving = Task { await stage.waits.wait(for: id, bound: .seconds(3600)) }
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    leaving.cancel()
    #expect(await leaving.value == .gaveUp)

    let record = await stage.records.read(id)
    #expect(record?.ending == nil, "giving up on a wait stops nothing")
    #expect(record?.id == id)
  }

  // @use-case:end registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.giving-up-writes-no-ending-and-stops-no-worker

  // @use-case:registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.a-task-already-cancelled-before-the-wait-begins-is-answered-rather-than-parked
  @Test func `a task already cancelled before the wait begins is answered rather than parked`(
  ) async {
    let stage = WaitStage()
    let id = await stage.started()
    let gone = Task { () -> Waited in
      while !Task.isCancelled {
        await Task.yield()
      }
      return await stage.waits.wait(for: id, bound: .seconds(3600))
    }
    gone.cancel()

    #expect(await gone.value == .gaveUp)
    #expect(await stage.waits.parkedCount == 0)
  }

  // @use-case:end registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.a-task-already-cancelled-before-the-wait-begins-is-answered-rather-than-parked

  // @use-case:registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.cancelling-the-same-waiter-twice-changes-nothing
  @Test func `cancelling the same waiter twice changes nothing`() async {
    let stage = WaitStage()
    let id = await stage.started()
    let leaving = Task { await stage.waits.wait(for: id, bound: .seconds(3600)) }
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    leaving.cancel()
    leaving.cancel()
    #expect(await leaving.value == .gaveUp)
    #expect(await stage.waits.parkedCount == 0)
  }

  // @use-case:end registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.cancelling-the-same-waiter-twice-changes-nothing

  // @use-case:registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.a-cancelled-wait-never-reports-an-ending
  @Test func `a cancelled wait never reports an ending`() async {
    let stage = WaitStage()
    let id = await stage.started()
    let leaving = Task { await stage.waits.wait(for: id, bound: .seconds(3600)) }
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    leaving.cancel()
    if case .ended = await leaving.value {
      Issue.record("a caller that gave up must never be handed an ending nobody wrote")
    }
  }
  // @use-case:end registry.waiting.a-waiters-own-cancellation-ends-its-wait-and-nothing-else#unit-tests.a-cancelled-wait-never-reports-an-ending
}
