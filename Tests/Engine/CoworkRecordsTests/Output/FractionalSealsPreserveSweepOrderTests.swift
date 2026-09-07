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
    // Start early in a wall-clock second, leaving most of it for two local writes.
    while Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1) > 0.2 {
      try await Task.sleep(for: .milliseconds(10))
    }
    let before = Date()
    try await output.seal(older)
    try await Task.sleep(for: .milliseconds(20))
    try await output.seal(newer)
    let after = Date()
    #expect(floor(before.timeIntervalSince1970) == floor(after.timeIntervalSince1970))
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
