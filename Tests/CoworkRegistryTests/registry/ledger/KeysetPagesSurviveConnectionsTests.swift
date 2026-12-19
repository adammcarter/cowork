import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.keyset-pages-survive-connections")
struct KeysetPagesSurviveConnectionsTests {
  // @use-case:registry.ledger.keyset-pages-survive-connections#unit-tests.transfer-and-authentication
  @Test func `transfer and authentication`() async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    for seed in 1 ... 5 {
      try await store.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
    }
    let first = try await ledger(records: store).traverse(limit: 2)
    #expect(first.records.count == 2)
    let cursor = try #require(first.cursor)
    let next = try await ledger(records: FileRecordStore(root: root.url)).traverse(
      cursor: cursor,
      limit: 2,
    )
    #expect(next.records.map(\.id) == [RecordStage.mint(seed: 3), RecordStage.mint(seed: 4)])
    await #expect(throws: (any Error).self) {
      try await ledger(records: store).traverse(
        LedgerFilter(task: "changed"),
        cursor: cursor,
        limit: 2,
      )
    }
    await #expect(throws: (any Error).self) {
      try await ledger(records: store).traverse(cursor: cursor + "x", limit: 2)
    }
    let foreign = try TemporaryRoot()
    await #expect(throws: (any Error).self) {
      try await ledger(records: FileRecordStore(root: foreign.url)).traverse(
        cursor: cursor,
        limit: 2,
      )
    }
    let mode = try FileManager.default
      .attributesOfItem(atPath: root.url.appending(path: ".ledger-secret")
        .path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
  }

  // @use-case:end registry.ledger.keyset-pages-survive-connections#unit-tests.transfer-and-authentication

  // @use-case:registry.ledger.keyset-pages-survive-connections#unit-tests.candidate-budget-and-damage
  @Test func `candidate budget and damage`() async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    for seed in 1 ... 6 {
      try await store.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
    }
    let damaged = root.url
      .appending(path: "dispatches/\(RecordStage.mint(seed: 3).value)/record.json")
    try Data("broken".utf8).write(to: damaged)
    let reader = ledger(records: store)
    let first = try await reader.traverse(LedgerFilter(backend: "absent"), limit: 2)
    #expect(first.records.isEmpty)
    #expect(first.refusals.isEmpty)
    let continuation: String = try #require(first.cursor)
    let second = try await reader.traverse(
      LedgerFilter(backend: "absent"),
      cursor: continuation,
      limit: 2,
    )
    #expect(second.refusals.count == 1)
    #expect(second.cursor != nil)
  }

  // @use-case:end registry.ledger.keyset-pages-survive-connections#unit-tests.candidate-budget-and-damage

  // @use-case:registry.ledger.keyset-pages-survive-connections#unit-tests.bounded-decodes-across-many-pages
  @Test(.soak) func `bounded decodes across many pages`() async throws {
    let root = try TemporaryRoot()
    let counter = MockCountingFileStatus()
    let store = FileRecordStore(root: root.url, inspecting: counter)
    for seed in 1 ... 1000 {
      try await store.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
    }
    var cursor: String?
    var seen: Set<DispatchID> = []
    repeat {
      let before = counter.recordReads
      let page = try await ledger(records: store).traverse(cursor: cursor, limit: 17)
      #expect(counter.recordReads - before <= 17)
      for record in page.records {
        #expect(seen.insert(record.id).inserted)
      }
      cursor = page.cursor
    } while cursor != nil
    #expect(seen.count == 1000)
  }

  // @use-case:end registry.ledger.keyset-pages-survive-connections#unit-tests.bounded-decodes-across-many-pages

  // @use-case:registry.ledger.keyset-pages-survive-connections#unit-tests.start-time-precedes-identifier-and-old-records-remain-readable
  @Test func `start time precedes identifier and old records remain readable`() async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    for seed in 1 ... 3 {
      let record = Record(
        id: RecordStage.mint(seed: UInt64(seed)),
        backend: "c",
        intent: "",
        origin: Origin(session: "s"),
        startedAt: Date(timeIntervalSince1970: Double(4 - seed)),
      )
      try await store.create(record)
      try FileManager.default
        .removeItem(at: root.url.appending(path: "dispatches/\(record.id.value)/order.json"))
    }
    let page = try await ledger(records: store).traverse(limit: 2)
    #expect(page.records.map(\.id) == [RecordStage.mint(seed: 3), RecordStage.mint(seed: 2)])
  }
  // @use-case:end registry.ledger.keyset-pages-survive-connections#unit-tests.start-time-precedes-identifier-and-old-records-remain-readable
}
