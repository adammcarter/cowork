import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.fractional-seals-preserve-sweep-order", .timeLimit(.minutes(1)))
struct FractionalSealsPreserveSweepOrderTests {
  // @use-case:records.output.fractional-seals-preserve-sweep-order#unit-tests.the-oldest-fraction-wins-over-reverse-id-order
  @Test func `the oldest fraction wins over reverse id order`() async throws {
    // Both seals land inside ONE second of the store's clock, twenty
    // milliseconds apart, so sweep order can only have come from the fraction.
    // The clock is a dial: the second they share is the setup, never a race
    // with the machine's own clock.
    let stage = try await Stage()

    #expect(stage.insideOneSecond, "both seals fell inside one second of the dial")
    #expect(try await stage.output.sweepSealed() == [stage.older])

    let ledger = stage.root.url
      .appending(path: "dispatches/\(stage.newer.value)/output.json")
    let object = try #require(JSONSerialization
      .jsonObject(with: Data(contentsOf: ledger)) as? [String: Any])
    let seconds = try #require(object["sealedAt"] as? Double)
    #expect(Date(timeIntervalSinceReferenceDate: seconds) > stage.before)
    #expect(Date(timeIntervalSinceReferenceDate: seconds) <= stage.after)
  }
  // @use-case:end records.output.fractional-seals-preserve-sweep-order#unit-tests.the-oldest-fraction-wins-over-reverse-id-order
}

// MARK: - Helpers

private extension FractionalSealsPreserveSweepOrderTests {
  /// Two dispatches sealed twenty milliseconds apart, early in one second of
  /// a dial the store reads its time from. The newer id sorts first, so only
  /// the fraction can put the older seal ahead of it.
  struct Stage {
    let root: TemporaryRoot
    let output: any OutputStoring
    let older: DispatchID
    let newer: DispatchID
    let before: Date
    let after: Date

    /// Whether the two seals fell inside one second, the only condition under
    /// which the order means anything.
    var insideOneSecond: Bool {
      floor(before.timeIntervalSince1970) == floor(after.timeIntervalSince1970)
    }

    init() async throws {
      root = try TemporaryRoot()
      let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000.05))
      let records = FileRecordStore(root: root.url)
      output = try FileOutputStore(
        root: root.url,
        ceilings: OutputCeilings(sealedBytesTotal: 10),
        now: { clock.date },
      )
      newer = RecordStage.mint(seed: 1)
      older = RecordStage.mint(seed: 2)
      for id in [older, newer] {
        try await records.create(RecordStage.record(id))
        try await output.append(Data(repeating: 1, count: 10), to: .stdout, of: id)
      }

      before = clock.date
      try await output.seal(older)
      clock.advance(by: .milliseconds(20))
      try await output.seal(newer)
      after = clock.date
    }
  }
}
