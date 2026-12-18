import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// An id the ledger has never heard of describes work that will never settle, so
/// a wait on one is a wait that never ends. It is refused by name instead — and
/// never as an ending, because a caller told its mistyped id "failed" will go
/// looking for a worker that never existed.
@Suite("registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang")
struct AWaitOnAnIdNobodyMintedIsAnAnswerNotAHangTests {
  // @use-case:registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.an-id-nobody-minted-is-refused-by-name-at-once
  @Test func `an id nobody minted is refused by name, at once`() async {
    let stage = WaitStage()
    let stranger = WaitStage.mint(seed: 99)

    #expect(await stage.waits.wait(for: stranger, bound: .seconds(3600))
      == .noSuchDispatch(stranger))
    #expect(await stage.waits.parkedCount == 0)
    #expect(stage.clock.sleeping == 0, "an unknown id turns no clock")
  }

  // @use-case:end registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.an-id-nobody-minted-is-refused-by-name-at-once

  // @use-case:registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.an-id-whose-record-was-removed-after-it-ended-is-refused-the-same-way
  @Test func `an id whose record was removed after it ended is refused the same way`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    try? await stage.records.remove(id)

    #expect(await stage.waits.wait(for: id, bound: .seconds(3600)) == .noSuchDispatch(id))
  }

  // @use-case:end registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.an-id-whose-record-was-removed-after-it-ended-is-refused-the-same-way

  // @use-case:registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.the-same-unknown-id-waited-on-twice-is-refused-twice
  @Test func `the same unknown id waited on twice is refused twice`() async {
    let stage = WaitStage()
    let stranger = WaitStage.mint(seed: 7)

    #expect(await stage.waits.wait(for: stranger, bound: .zero) == .noSuchDispatch(stranger))
    #expect(await stage.waits.wait(for: stranger, bound: .zero) == .noSuchDispatch(stranger))
  }

  // @use-case:end registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.the-same-unknown-id-waited-on-twice-is-refused-twice

  // @use-case:registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.an-unknown-id-is-never-answered-with-an-ending
  @Test func `an unknown id is never answered with an ending`() async {
    let stage = WaitStage()
    let known = await stage.started()
    await stage.settle(known, stage.ending(.failed, exitStatus: 2))
    let stranger = WaitStage.mint(seed: 42)

    let waited = await stage.waits.wait(for: stranger, bound: .zero)
    if case .ended = waited {
      Issue.record("an unknown id must never be read as work that failed")
    }
    #expect(waited == .noSuchDispatch(stranger))
  }
  // @use-case:end registry.waiting.a-wait-on-an-id-nobody-minted-is-an-answer-not-a-hang#unit-tests.an-unknown-id-is-never-answered-with-an-ending
}
