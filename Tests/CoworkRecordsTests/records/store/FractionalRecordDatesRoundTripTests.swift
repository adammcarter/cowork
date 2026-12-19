import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.store.fractional-record-dates-round-trip")
struct FractionalRecordDatesRoundTripTests {
  // @use-case:records.store.fractional-record-dates-round-trip#unit-tests.fractional-start-and-ending-read-exactly-as-written
  @Test(arguments: [Date(timeIntervalSince1970: 1_725_000_000.1234567), Date()])
  func `fractional start and ending read exactly as written`(date: Date) async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let id = RecordStage.mint()
    var record = Record(
      id: id,
      backend: "c",
      intent: "fractions",
      origin: Origin(session: "s"),
      startedAt: date,
    )
    try await store.create(record)
    #expect(try await store.read(id) == record)
    let ending = Ending(state: .succeeded, at: date.addingTimeInterval(0.2345678))
    try await store.end(id, with: ending)
    record.ending = ending
    #expect(try await store.read(id) == record)
  }
  // @use-case:end records.store.fractional-record-dates-round-trip#unit-tests.fractional-start-and-ending-read-exactly-as-written
}
