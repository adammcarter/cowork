import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.tags-survive-record-round-trips")
struct TagsSurviveRecordRoundTripsTests {
  // @use-case:registry.ledger.tags-survive-record-round-trips#unit-tests.tagged-records
  @Test func `tagged records`() async throws {
    let root = try TemporaryRoot()
    let stores: [any RecordStoring] = [MemoryRecordStore(), FileRecordStore(root: root.url)]
    for store in stores {
      let record = Record(
        id: RecordStage.mint(),
        backend: "c",
        intent: "",
        origin: Origin(session: "s"),
        startedAt: Date(timeIntervalSince1970: 0),
        tags: ["é", "é", "\n"],
      )
      try await store.create(record)
      let read = try await ledger(records: store).status(record.id.value)
      #expect(read.tags == ["é", "é", "\n"])
    }
    let fresh = ledger(records: FileRecordStore(root: root.url))
    #expect(try await fresh.status(RecordStage.mint().value).tags == ["é", "é", "\n"])
  }

  // @use-case:end registry.ledger.tags-survive-record-round-trips#unit-tests.tagged-records

  // @use-case:registry.ledger.tags-survive-record-round-trips#unit-tests.older-and-malformed-json
  @Test func `older and malformed JSON`() throws {
    let record = RecordStage.record(RecordStage.mint())
    let data = try JSONEncoder().encode(record)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object.removeValue(forKey: "tags")
    #expect(try decode(object).tags == nil)
    object["tags"] = NSNull()
    #expect(try decode(object).tags == nil)
    object["tags"] = [String]()
    #expect(try decode(object).tags?.isEmpty == true)
    object["tags"] = 7
    #expect(throws: (any Error).self) { try decode(object) }
  }

  // @use-case:end registry.ledger.tags-survive-record-round-trips#unit-tests.older-and-malformed-json

  // @use-case:registry.ledger.tags-survive-record-round-trips#unit-tests.concurrent-tag-reads
  @Test(.soak) func `concurrent tag reads`() async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    var record = RecordStage.record(RecordStage.mint())
    record.tags = ["one", "two"]
    try await store.create(record)
    let reader = ledger(records: store)
    let id = record.id
    try await withThrowingTaskGroup(of: [String]?.self) { group in
      for _ in 0 ..< 200 {
        group.addTask { try await reader.status(id.value).tags }
      }
      for try await tags in group {
        #expect(tags == ["one", "two"])
      }
    }
  }
  // @use-case:end registry.ledger.tags-survive-record-round-trips#unit-tests.concurrent-tag-reads
}

private extension TagsSurviveRecordRoundTripsTests {
  func decode(_ object: [String: Any]) throws -> Record {
    try JSONDecoder().decode(Record.self, from: JSONSerialization.data(withJSONObject: object))
  }
}
