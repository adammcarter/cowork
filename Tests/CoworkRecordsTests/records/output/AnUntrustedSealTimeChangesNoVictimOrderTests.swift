import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

@Suite("records.output.an-untrusted-seal-time-changes-no-victim-order", .timeLimit(.minutes(1)))
struct AnUntrustedSealTimeChangesNoVictimOrderTests {
  // @use-case:records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.an-epoch-seal-time-does-not-make-a-generation-the-first-victim
  @Test func `an epoch seal time does not make a generation the first victim`() async throws {
    let stage = try await Stage(ceiling: 20, count: 3)
    try stage.plant(
      seconds: Date(timeIntervalSince1970: 0).timeIntervalSinceReferenceDate,
      on: stage.ids[2],
    )
    #expect(try await stage.output.sweepSealed() == [stage.ids[0]])
    #expect(try await stage.output.sealedBytes() == 20)
  }

  // @use-case:end records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.an-epoch-seal-time-does-not-make-a-generation-the-first-victim

  // @use-case:records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.a-far-future-seal-time-does-not-make-a-generation-immortal
  @Test func `a far future seal time does not make a generation immortal`() async throws {
    let stage = try await Stage(ceiling: 5, count: 3)
    try stage.plant(seconds: Date.distantFuture.timeIntervalSinceReferenceDate, on: stage.ids[0])
    let removed = try await stage.output.sweepSealed()
    #expect(Set(removed) == Set(stage.ids))
    #expect(try await stage.output.sealedBytes() == 0)
  }

  // @use-case:end records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.a-far-future-seal-time-does-not-make-a-generation-immortal

  // @use-case:records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.honest-seal-times-keep-their-own-order
  @Test func `honest seal times keep their own order`() async throws {
    let stage = try await Stage(ceiling: 20, count: 3)
    #expect(try await stage.output.sweepSealed() == [stage.ids[0]])
  }

  // @use-case:end records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.honest-seal-times-keep-their-own-order

  // @use-case:records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.a-seal-time-is-trusted-only-between-the-minting-and-now
  @Test func `a seal time is trusted only between the minting and now`() throws {
    let id = Stage.mint(millisecondsAgo: 60000)
    let minted = try #require(id.mintedAt)
    let now = Date()
    #expect(!FileOutputStore.trusts(Date(timeIntervalSince1970: 0), of: id, now: now))
    #expect(!FileOutputStore.trusts(.distantFuture, of: id, now: now))
    #expect(FileOutputStore.trusts(minted.addingTimeInterval(1), of: id, now: now))
  }
  // @use-case:end records.output.an-untrusted-seal-time-changes-no-victim-order#unit-tests.a-seal-time-is-trusted-only-between-the-minting-and-now
}

private extension AnUntrustedSealTimeChangesNoVictimOrderTests {
  struct Stage {
    let root: TemporaryRoot
    let output: FileOutputStore
    /// Oldest minted and sealed first.
    let ids: [DispatchID]

    init(ceiling: Int, count: Int) async throws {
      root = try TemporaryRoot()
      let clock = ManualClock()
      output = try FileOutputStore(
        root: root.url,
        ceilings: OutputCeilings(sealedBytesTotal: ceiling),
        now: { clock.date },
      )
      let records = FileRecordStore(root: root.url)
      var minted: [DispatchID] = []
      for index in 0 ..< count {
        let id = Self.mint(millisecondsAgo: UInt64((count - index) * 60000), from: clock.date)
        minted.append(id)
        try await records.create(RecordStage.record(id))
        try await output.append(Data(repeating: 7, count: 10), to: .stdout, of: id)
      }
      for id in minted {
        try await output.seal(id)
        clock.advance(by: .milliseconds(15))
      }
      ids = minted
    }

    static func mint(
      millisecondsAgo: UInt64,
      from date: Date = Date(),
    ) -> DispatchID {
      var random = SeededGenerator(seed: millisecondsAgo &+ 1)
      let now = UInt64(date.timeIntervalSince1970 * 1000)
      return DispatchID(minting: &random, at: now - millisecondsAgo)
    }

    func plant(seconds: TimeInterval, on id: DispatchID) throws {
      let ledger = root.url.appending(path: "dispatches/\(id.value)/output.json")
      var object = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: ledger)) as? [String: Any],
      )
      object["sealedAt"] = seconds
      try JSONSerialization.data(withJSONObject: object).write(to: ledger)
    }
  }
}
