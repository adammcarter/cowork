//: @use-case:records.model.completion_survives_a_round_trip
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.model.completion_survives_a_round_trip")
struct CompletionSurvivesARoundTripTests {
  @Test(arguments: [[], ["identity unknown: 雪"]])
  func `round trip`(notes: [String]) async throws {
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .cancelled, at: Date())
    record.completion = Completion(at: Date(), processObserved: notes.isEmpty, notes: notes)
    let decoded = try JSONDecoder().decode(Record.self, from: JSONEncoder().encode(record))
    #expect(decoded == record)
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    try await store.create(record)
    #expect(try await store.read(record.id) == record)
  }

  @Test func `legacy ending is unproven`() throws {
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .succeeded, at: Date())
    let bytes = try JSONEncoder().encode(record)
    let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(object["completion"] == nil)
    let decoded = try JSONDecoder().decode(Record.self, from: bytes)
    #expect(decoded.ending != nil)
    #expect(decoded.completion == nil)
  }
}

//: @use-case:end records.model.completion_survives_a_round_trip
