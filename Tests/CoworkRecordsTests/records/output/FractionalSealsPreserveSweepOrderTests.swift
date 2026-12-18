import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.fractional-seals-preserve-sweep-order")
struct FractionalSealsPreserveSweepOrderTests {
  // @use-case:records.output.fractional-seals-preserve-sweep-order#unit-tests.the-oldest-fraction-wins-over-reverse-id-order
  @Test func `the oldest fraction wins over reverse id order`() async throws {
    // Both seals have to land inside ONE wall-clock second, so that sweep order
    // can only have come from the fraction. That is the test's SETUP, not its
    // subject: on a slower machine the two writes straddle a second and the
    // test would fail as though the product were wrong.
    //
    // So it is attempted rather than assumed — start early in a second, and if
    // the writes ran over the edge, start again. Each attempt builds its OWN
    // world: a seal happens once per dispatch, so a retry re-using the last
    // attempt's ids is refused for sealing them twice, which is how this
    // failed on a runner while passing on every laptop it was written on.
    var attempt = try await Attempt()
    var attempts = 1
    while !attempt.insideOneSecond, attempts < 10 {
      attempts += 1
      attempt = try await Attempt()
    }

    #expect(
      attempt.insideOneSecond,
      "two local seals never fell inside one second in \(attempts) attempts",
    )
    #expect(try await attempt.output.sweepSealed() == [attempt.older])

    let ledger = attempt.root.url
      .appending(path: "dispatches/\(attempt.newer.value)/output.json")
    let object = try #require(JSONSerialization
      .jsonObject(with: Data(contentsOf: ledger)) as? [String: Any])
    let seconds = try #require(object["sealedAt"] as? Double)
    #expect(Date(timeIntervalSinceReferenceDate: seconds) >= attempt.before)
    #expect(Date(timeIntervalSinceReferenceDate: seconds) <= attempt.after)
  }
  // @use-case:end records.output.fractional-seals-preserve-sweep-order#unit-tests.the-oldest-fraction-wins-over-reverse-id-order
}

// MARK: - Helpers

private extension FractionalSealsPreserveSweepOrderTests {
  /// One run at sealing two dispatches inside a single wall-clock second, in a
  /// directory of its own so it owes nothing to the attempt before it.
  struct Attempt {
    let root: TemporaryRoot
    let output: any OutputStoring
    let older: DispatchID
    let newer: DispatchID
    let before: Date
    let after: Date

    /// Whether this attempt's two seals fell inside one second, which is the
    /// only condition under which its assertions mean anything.
    var insideOneSecond: Bool {
      floor(before.timeIntervalSince1970) == floor(after.timeIntervalSince1970)
    }

    init() async throws {
      root = try TemporaryRoot()
      let records = FileRecordStore(root: root.url)
      output = try FileOutputStore(
        root: root.url,
        ceilings: OutputCeilings(sealedBytesTotal: 10),
      )
      newer = WaitStage.mint(seed: 1)
      older = WaitStage.mint(seed: 2)
      for id in [older, newer] {
        try await records.create(WaitStage.record(id))
        try await output.append(Data(repeating: 1, count: 10), to: .stdout, of: id)
      }

      // Start early in a second, so the twenty milliseconds between the seals
      // have somewhere to go before the edge.
      while Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1) > 0.1 {
        try await Task.sleep(for: .milliseconds(5))
      }
      before = Date()
      try await output.seal(older)
      try await Task.sleep(for: .milliseconds(20))
      try await output.seal(newer)
      after = Date()
    }
  }
}
