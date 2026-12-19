import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

/// Age and the quota choose victims by different orders, so a quota that ran
/// first would take a second transcript to free space the age rule was about
/// to free anyway.
@Suite("daemon.inheritance.the-age-sweep-runs-before-the-quota", .timeLimit(.minutes(1)))
struct TheAgeSweepRunsBeforeTheQuotaTests {
  // @use-case:daemon.inheritance.the-age-sweep-runs-before-the-quota#unit-tests.the-expired-transcript-goes-and-the-oldest-by-seal-order-survives
  @Test func `the expired transcript goes and the oldest by seal order survives`() async throws {
    let stage = try await Stage(ceiling: 30)
    let cutoff = Date().addingTimeInterval(-60)
    try stage.expire(stage.ids[2], at: Date().addingTimeInterval(-600))

    await OutputRetention(records: stage.records, output: stage.output).sweep(before: cutoff)

    #expect(try await stage.bytes(stage.ids[2]) == 0, "the expired transcript is gone")
    #expect(try await stage.bytes(stage.ids[0]) == 10, "the oldest by seal order survives")
    #expect(try await stage.bytes(stage.ids[1]) == 10)
    #expect(try await stage.bytes(stage.ids[3]) == 10)
    #expect(try await stage.output.sealedBytes() == 30, "the ceiling is still honoured")
  }

  // @use-case:end daemon.inheritance.the-age-sweep-runs-before-the-quota#unit-tests.the-expired-transcript-goes-and-the-oldest-by-seal-order-survives

  // @use-case:daemon.inheritance.the-age-sweep-runs-before-the-quota#unit-tests.the-quota-still-runs-when-age-leaves-it-over-the-ceiling
  @Test func `the quota still runs when age leaves it over the ceiling`() async throws {
    let stage = try await Stage(ceiling: 20)
    await OutputRetention(records: stage.records, output: stage.output)
      .sweep(before: Date().addingTimeInterval(-60))
    #expect(try await stage.output.sealedBytes() <= 20)
    #expect(try await stage.bytes(stage.ids[0]) == 0, "the oldest by seal order goes first")
  }
  // @use-case:end daemon.inheritance.the-age-sweep-runs-before-the-quota#unit-tests.the-quota-still-runs-when-age-leaves-it-over-the-ceiling
}

private extension TheAgeSweepRunsBeforeTheQuotaTests {
  struct Stage {
    let root: TemporaryRoot
    let records: FileRecordStore
    let output: FileOutputStore
    /// Sealed oldest first.
    let ids: [DispatchID]

    init(ceiling: Int) async throws {
      root = try TemporaryRoot()
      records = FileRecordStore(root: root.url)
      // Each seal a second after the last on a dial of its own, so seal order
      // is stated rather than left to the wall clock moving between them.
      let sealing = ManualClock(now: Date())
      output = try FileOutputStore(
        root: root.url,
        ceilings: OutputCeilings(sealedBytesTotal: ceiling),
        now: { sealing.date },
      )
      var minted: [DispatchID] = []
      for index in 0 ..< 4 {
        let id = DaemonStage.id(index + 1)
        minted.append(id)
        try await records.create(RecordStage.record(id))
        try await output.append(Data(repeating: 5, count: 10), to: .stdout, of: id)
        try await output.seal(id)
        try await records.end(id, with: Ending(state: .succeeded, at: Date(), exitStatus: 0))
        try await records.complete(id, with: Completion(at: Date(), processObserved: true))
        sealing.advance(by: .seconds(1))
      }
      ids = minted
    }

    /// Ages one sealed transcript by rewriting the seal time in its ledger.
    func expire(_ id: DispatchID, at moment: Date) throws {
      let ledger = root.url.appending(path: "dispatches/\(id.value)/output.json")
      var object = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: ledger)) as? [String: Any],
      )
      object["sealedAt"] = moment.timeIntervalSinceReferenceDate
      try JSONSerialization.data(withJSONObject: object).write(to: ledger)
    }

    func bytes(_ id: DispatchID) async throws -> Int {
      try await output.read(.stdout, of: id).bytes.count
    }
  }
}
