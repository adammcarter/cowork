import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// Nothing about an ended dispatch will ever change, so there is nothing to wait
/// for. A wait that parked on one would hold a caller for a bound it could never
/// need, and would let work that is over accumulate watchers.
@Suite(
  "registry.waiting.a-dispatch-that-has-already-ended-answers-at-once",
  .timeLimit(.minutes(1)),
)
struct ADispatchThatHasAlreadyEndedAnswersAtOnceTests {
  // @use-case:registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.whatever-the-bound-an-ended-dispatch-answers-with-its-ending
  @Test(arguments: [Duration.zero, .seconds(1), .seconds(3600)])
  func `whatever the bound, an ended dispatch answers with its ending`(bound: Duration) async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))

    guard case let .ended(ending) = await stage.waits.wait(for: id, bound: bound) else {
      Issue.record("an ended dispatch must answer with its ending")
      return
    }
    #expect(ending.state == .succeeded)
  }

  // @use-case:end registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.whatever-the-bound-an-ended-dispatch-answers-with-its-ending

  // @use-case:registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.nothing-is-parked-and-the-clock-is-never-turned
  @Test func `nothing is parked and the clock is never turned`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.failed, exitStatus: 1))

    _ = await stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await stage.waits.parkedCount == 0)
    #expect(stage.clock.sleeping == 0, "an ended dispatch registers no sleeper")
  }

  // @use-case:end registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.nothing-is-parked-and-the-clock-is-never-turned

  // @use-case:registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.waiting-on-ended-work-many-times-over-answers-the-same-way-every-time
  @Test func `waiting on ended work many times over answers the same way every time`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.timedOut, reason: "timed out after 30 seconds"))

    for _ in 0 ..< 20 {
      guard case let .ended(ending) = await stage.waits.wait(for: id, bound: .seconds(3600)) else {
        Issue.record("every wait on ended work answers with the ending")
        return
      }
      #expect(ending.reason == "timed out after 30 seconds")
    }
    #expect(await stage.waits.parkedCount == 0, "ended work cannot accumulate waiters")
  }

  // @use-case:end registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.waiting-on-ended-work-many-times-over-answers-the-same-way-every-time

  // @use-case:registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.an-ending-without-completion-is-pending
  @Test(arguments: [Duration.zero, .milliseconds(30)])
  func `an ending without completion is pending`(bound: Duration) async throws {
    let records = MemoryRecordStore()
    let id = WaitStage.mint()
    try await records.create(WaitStage.record(id))
    try await records.end(id, with: Ending(state: .succeeded, at: Date()))
    let fresh = Waits(records: records)
    #expect(await fresh.wait(for: id, bound: bound) == .boundElapsed(after: bound, waitsRunOut: 1))
  }

  // @use-case:end registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.an-ending-without-completion-is-pending

  // @use-case:registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.a-fresh-registry-notices-completion-without-an-in-memory-notification
  @Test func `a fresh registry notices completion without an in memory notification`(
  ) async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let id = WaitStage.mint()
    try await records.create(WaitStage.record(id))
    let ending = Ending(state: .succeeded, at: Date())
    try await records.end(id, with: ending)
    let clock = ManualClock()
    let rereads = ManualClock()
    let fresh = Waits(records: FileRecordStore(root: root.url), clock: clock, rereading: rereads)
    let answer = Observed<Waited>()
    let waiting = Task { await answer.put(fresh.wait(for: id, bound: .seconds(2))) }
    // The watch sleeps only once the wait's own read found the work unfinished.
    await rereads.parked(atLeast: 1)
    #expect(await answer.value == nil)
    try await records.complete(id, with: Completion(at: Date(), processObserved: true))
    rereads.advance(by: .milliseconds(25))
    await waiting.value
    #expect(await answer.value == .ended(ending))
  }
  // @use-case:end registry.waiting.a-dispatch-that-has-already-ended-answers-at-once#unit-tests.a-fresh-registry-notices-completion-without-an-in-memory-notification
}
