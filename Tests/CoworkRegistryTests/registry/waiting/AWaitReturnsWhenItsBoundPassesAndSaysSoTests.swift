import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// A bound is a ceiling on the CALL and never on the work. It has to be said
/// out loud which of the two happened: a caller that reads "your time is up" as
/// "it finished" has been handed a result cowork never established.
@Suite("registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so")
struct AWaitReturnsWhenItsBoundPassesAndSaysSoTests {
  // @use-case:registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-bound-that-elapses-says-so-and-says-it-was-not-an-ending
  @Test func `a bound that elapses says so, and says it was not an ending`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(5))
    #expect(await eventually { stage.clock.sleeping == 1 })

    stage.clock.advance(by: .seconds(5))
    #expect(await waited == .boundElapsed(after: .seconds(5), waitsRunOut: 1))
  }

  // @use-case:end registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-bound-that-elapses-says-so-and-says-it-was-not-an-ending

  // @use-case:registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-negative-bound-is-refused-by-name-and-parks-nobody
  @Test func `a negative bound is refused by name and parks nobody`() async {
    let stage = WaitStage()
    let id = await stage.started()

    #expect(await stage.waits.wait(for: id, bound: .seconds(-1)) == .badBound(.seconds(-1)))
    #expect(await stage.waits.parkedCount == 0)
    #expect(stage.clock.sleeping == 0)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-negative-bound-is-refused-by-name-and-parks-nobody

  // @use-case:registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-zero-bound-on-running-work-is-a-read-answered-at-once
  @Test func `a zero bound on running work is a read, answered at once`() async {
    let stage = WaitStage()
    let id = await stage.started()

    #expect(await stage.waits.wait(for: id, bound: .zero)
      == .boundElapsed(after: .zero, waitsRunOut: 1))
    #expect(await stage.waits.parkedCount == 0)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-zero-bound-on-running-work-is-a-read-answered-at-once

  // @use-case:registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-zero-bound-on-work-that-has-ended-answers-with-the-ending
  @Test func `a zero bound on work that has ended answers with the ending`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))

    guard case .ended = await stage.waits.wait(for: id, bound: .zero) else {
      Issue.record("a zero bound on ended work must answer with the ending")
      return
    }
  }

  // @use-case:end registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-zero-bound-on-work-that-has-ended-answers-with-the-ending

  // @use-case:registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.the-worker-is-untouched-by-a-bound-running-out
  @Test func `the worker is untouched by a bound running out`() async {
    /// The one rule that makes a bound safe to use: giving up on the call gives
    /// up on nothing else. Nothing is written and the work goes on.
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(5))
    #expect(await eventually { stage.clock.sleeping == 1 })
    stage.clock.advance(by: .seconds(5))
    _ = await waited

    let record = await stage.records.read(id)
    #expect(record?.ending == nil, "the bound wrote no ending")

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    guard case let .ended(ending) = await stage.waits.wait(for: id, bound: .zero) else {
      Issue.record("the dispatch must still be waitable after a bound elapsed")
      return
    }
    #expect(ending.state == .succeeded)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.the-worker-is-untouched-by-a-bound-running-out

  // @use-case:registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-bound-is-a-race-the-ending-can-win
  @Test func `a bound is a race the ending can win`() async {
    /// The bound and the settlement race; the settlement winning must leave
    /// nothing behind that could later fire on a call that has already answered.
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(5))
    #expect(await eventually { stage.clock.sleeping == 1 })

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    guard case .ended = await waited else {
      Issue.record("the settlement won the race and the answer must say so")
      return
    }
    stage.clock.advance(by: .seconds(60))
    #expect(await stage.waits.parkedCount == 0)
  }
  // @use-case:end registry.waiting.a-wait-returns-when-its-bound-passes-and-says-so#unit-tests.a-bound-is-a-race-the-ending-can-win
}
