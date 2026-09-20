//: @use-case:records.output.fractional_seals_preserve_sweep_order
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.fractional_seals_preserve_sweep_order")
struct FractionalSealsPreserveSweepOrderTests {
  @Test func `the oldest fraction wins over reverse id order`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output: any OutputStoring = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(sealedBytesTotal: 10),
    )
    let newer = WaitStage.mint(seed: 1)
    let older = WaitStage.mint(seed: 2)
    for id in [older, newer] {
      try await records.create(WaitStage.record(id))
      try await output.append(Data(repeating: 1, count: 10), to: .stdout, of: id)
    }
    // Both seals have to land inside ONE wall-clock second, so that sweep order
    // can only have come from the fraction. That is the test's SETUP, not its
    // subject — and on a slower machine the two writes straddled a second and
    // failed as though the product were wrong. So it is attempted rather than
    // assumed: start early in a second, and if the writes ran over the edge,
    // start again.
    var before = Date()
    var after = Date()
    var attempts = 0
    repeat {
      attempts += 1
      while Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1) > 0.1 {
        try await Task.sleep(for: .milliseconds(5))
      }
      before = Date()
      try await output.seal(older)
      try await Task.sleep(for: .milliseconds(20))
      try await output.seal(newer)
      after = Date()
    } while floor(before.timeIntervalSince1970) != floor(after.timeIntervalSince1970)
      && attempts < 10
    #expect(
      floor(before.timeIntervalSince1970) == floor(after.timeIntervalSince1970),
      "two local seals never fell inside one second in \(attempts) attempts",
    )
    #expect(try await output.sweepSealed() == [older])
    let ledger = root.url.appending(path: "dispatches/\(newer.value)/output.json")
    let object = try #require(JSONSerialization
      .jsonObject(with: Data(contentsOf: ledger)) as? [String: Any])
    let seconds = try #require(object["sealedAt"] as? Double)
    #expect(Date(timeIntervalSinceReferenceDate: seconds) >= before)
    #expect(Date(timeIntervalSinceReferenceDate: seconds) <= after)
  }
}

//: @use-case:end records.output.fractional_seals_preserve_sweep_order
