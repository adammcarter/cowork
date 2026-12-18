import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.legacy.legacy-history-is-unproven")
struct LegacyHistoryIsUnprovenTests {
  // @use-case:records.legacy.legacy-history-is-unproven#unit-tests.file-and-fake-readers-preserve-history-without-claiming-legacy-supervision
  @Test(arguments: ["succeeded", "running", "timed_out"])
  func `file and fake readers preserve history without claiming legacy supervision`(
    _ state: String,
  ) async throws {
    let fixture = try LegacyRecordsFixture(state: state)
    let file: any LegacyRecordReading = FileLegacyRecordReader(root: fixture.root.url)
    let history = try await file.list()
    let record = try #require(history.first)
    let fake: any LegacyRecordReading = MemoryLegacyRecordReader(history)
    #expect(try await fake.read(record.id) == record)
    #expect(record.id.value == LegacyRecordsFixture.id)
    #expect(record.origin.host == "legacy")
    #expect(record.origin.session == "legacy-session")
    #expect(record.intent == "Old history 雪")
    #expect(record.continuation == "resume-token")
    #expect(record.tags == ["history"])
    #expect(record.completion == nil)
    #expect(record.predecessorInheritanceProven == false)
    #expect(record.settlementFault?.contains("legacy daemon") == true)
    #expect(try await FileRecordStore(root: fixture.root.url).list() == history)
    #expect(try await FileRecordStore(root: fixture.root.url).uncompleted().isEmpty)
  }

  // @use-case:end records.legacy.legacy-history-is-unproven#unit-tests.file-and-fake-readers-preserve-history-without-claiming-legacy-supervision

  // @use-case:records.legacy.legacy-history-is-unproven#unit-tests.unrepresentable-legacy-states-are-explicit-rather-than-invented-success
  @Test(arguments: ["unknown", "blocked", "needs_input"])
  func `unrepresentable legacy states are explicit rather than invented success`(
    _ state: String,
  ) async throws {
    let fixture = try LegacyRecordsFixture(state: state)
    let inventory = try await FileLegacyRecordReader(root: fixture.root.url).inventory()
    if state == "unknown" {
      #expect(inventory.records.isEmpty)
      #expect(inventory.refusals.count == 1)
    } else {
      let record = try #require(inventory.records.first)
      #expect(record.ending?.state == .failed)
      #expect(record.ending?.reason?.contains(state) == true)
    }
  }

  // @use-case:end records.legacy.legacy-history-is-unproven#unit-tests.unrepresentable-legacy-states-are-explicit-rather-than-invented-success

  // @use-case:records.legacy.legacy-history-is-unproven#unit-tests.corrupt-neighbor-is-reported-instead-of-hiding-readable-legacy-history
  @Test func `corrupt neighbor is reported instead of hiding readable legacy history`(
  ) async throws {
    let fixture = try LegacyRecordsFixture()
    let bad = fixture.root.url.appending(path: "d_12345678-1234-4321-ABCD-123456789ABD")
    try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
    try Data("broken".utf8).write(to: bad.appending(path: "record.json"))
    let inventory = try await FileLegacyRecordReader(root: fixture.root.url).inventory()
    #expect(inventory.records.count == 1)
    #expect(inventory.refusals.count == 1)
  }
  // @use-case:end records.legacy.legacy-history-is-unproven#unit-tests.corrupt-neighbor-is-reported-instead-of-hiding-readable-legacy-history
}
