import CoworkContract
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

@Suite("records.store.untrusted-inventory-entries-are-refused")
struct UntrustedInventoryEntriesAreRefusedTests {
  // @use-case:records.store.untrusted-inventory-entries-are-refused#unit-tests.inventory-refuses-untrusted-entries-by-dispatch-id
  @Test(arguments: [
    "directory-link",
    "record-link",
    "parent-link",
    "parent-mode",
    "directory-owner",
    "record-owner",
    "parent-owner",
  ])
  func `inventory refuses untrusted entries by dispatch id`(kind: String) async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let records = FileRecordStore(root: root.url)
    try await records.create(RecordStage.record(id))
    let parent = root.url.appending(path: "dispatches")
    let directory = parent.appending(path: id.value)
    let file = directory.appending(path: "record.json")
    let target = kind.hasPrefix("parent") ? parent : kind.hasPrefix("directory") ? directory : file
    let reading: any RecordStoring
    if kind.hasSuffix("owner") {
      reading = try FileRecordStore(
        root: root.url,
        inspecting: MockForeignFileStatus(at: target.path),
      )
    } else {
      reading = records
      if kind == "parent-mode" {
        #expect(chmod(parent.path, 0o777) == 0)
      } else {
        let displaced = root.url.appending(path: "displaced")
        try FileManager.default.moveItem(at: target, to: displaced)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: displaced)
      }
    }
    let inventory = try await reading.inventory()
    #expect(inventory.records.isEmpty)
    #expect(inventory.refusals.count == 1)
    guard case let .unreadable(refused, reason)? = inventory.refusals.first else {
      Issue.record("expected a named per-record trust refusal")
      return
    }
    #expect(refused == id)
    #expect(reason.contains(target.path))
    if kind.hasSuffix("owner") {
      #expect(reason.contains("owned"))
    }
  }

  // @use-case:end records.store.untrusted-inventory-entries-are-refused#unit-tests.inventory-refuses-untrusted-entries-by-dispatch-id

  // @use-case:records.store.untrusted-inventory-entries-are-refused#unit-tests.one-refused-record-does-not-hide-an-owned-record
  @Test func `one refused record does not hide an owned record`() async throws {
    let root = try TemporaryRoot()
    let records: any RecordStoring = FileRecordStore(root: root.url)
    let first = RecordStage.mint(seed: 1)
    let second = RecordStage.mint(seed: 2)
    try await records.create(RecordStage.record(first))
    try await records.create(RecordStage.record(second))
    let path = root.url.appending(path: "dispatches/\(first.value)/record.json")
    let other = root.url.appending(path: "elsewhere")
    try FileManager.default.moveItem(at: path, to: other)
    try FileManager.default.createSymbolicLink(at: path, withDestinationURL: other)
    let inventory = try await records.inventory()
    #expect(inventory.records.map(\.id) == [second])
    #expect(inventory.refusals.count == 1)
  }
  // @use-case:end records.store.untrusted-inventory-entries-are-refused#unit-tests.one-refused-record-does-not-hide-an-owned-record
}
