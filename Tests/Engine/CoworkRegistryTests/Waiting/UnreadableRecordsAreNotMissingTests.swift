//: @use-case:registry.waiting.unreadable_records_are_not_missing
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.waiting.unreadable_records_are_not_missing")
struct UnreadableRecordsAreNotMissingTests {
  @Test func `corrupt existing records are refused distinctly from absence`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    try Data("{ not json".utf8)
      .write(to: root.url.appending(path: "dispatches/\(id.value)/record.json"))
    let waits: any Waiting = Waits(records: store)
    for _ in 0 ..< 2 {
      let answer = await waits.wait(for: id, bound: .seconds(5))
      #expect(answer != .noSuchDispatch(id))
      guard case let .recordUnreadable(.unreadable(failedID, reason)) = answer else {
        Issue.record("expected the named unreadable-record failure")
        continue
      }
      #expect(failedID == id)
      #expect(!reason.isEmpty)
    }
    let missing = WaitStage.mint(seed: 2)
    #expect(await waits.wait(for: missing, bound: .seconds(5)) == .noSuchDispatch(missing))
  }
}

//: @use-case:end registry.waiting.unreadable_records_are_not_missing
