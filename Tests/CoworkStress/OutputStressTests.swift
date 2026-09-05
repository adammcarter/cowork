import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// Output at the ceilings, at volume. Opt-in with COWORK_STRESS=1.
struct OutputStressTests {
  @Test func `a megabyte ceiling holds under ten megabytes of writes, in bounded time`(
  ) async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let store = FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(liveBytesPerSource: 1 << 20),
    )
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1)
    try await records.create(Record(
      id: id, backend: "b", intent: "Soak", origin: Origin(session: "s"), startedAt: Date(),
    ))
    let chunk = Data(repeating: UInt8(ascii: "x"), count: 64 << 10)
    let started = Date()
    for _ in 0 ..< 160 {
      try await store.append(chunk, to: .stdout, of: id)
    }
    let elapsed = Date().timeIntervalSince(started)
    let out = try await store.read(.stdout, of: id)
    #expect(out.bytes.count == 1 << 20)
    #expect(out.droppedBytes == 9 << 20)
    #expect(elapsed < 10, "\(elapsed)s")
  }

  @Test func `a thousand sealed dispatches sweep to the ceiling in bounded time`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let store = FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(sealedBytesTotal: 100 * 1000),
    )
    var random = SeededGenerator(seed: 2)
    for index in 0 ..< 1000 {
      let id = DispatchID(minting: &random, at: UInt64(index))
      try await records.create(Record(
        id: id, backend: "b", intent: "Soak", origin: Origin(session: "s"), startedAt: Date(),
      ))
      try await store.append(Data(repeating: 0, count: 1000), to: .stdout, of: id)
      try await store.seal(id)
    }
    let started = Date()
    let removed = try await store.sweepSealed()
    #expect(removed.count == 900)
    #expect(try await store.sealedBytes() == 100 * 1000)
    #expect(Date().timeIntervalSince(started) < 10)
  }
}
