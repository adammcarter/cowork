import CoworkContract
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

@Suite("records.store.atomic-writes-reject-redirected-parents")
struct AtomicWritesRejectRedirectedParentsTests {
  // @use-case:records.store.atomic-writes-reject-redirected-parents#unit-tests.replacement-after-publication-cannot-redirect-permissions
  @Test(arguments: [false, true])
  func `replacement after publication cannot redirect permissions`(exclusive: Bool) throws {
    let root = try TemporaryRoot()
    let victim = root.url.appending(path: "victim")
    try Data("untouched".utf8).write(to: victim)
    #expect(chmod(victim.path, 0o640) == 0)
    let target = root.url.appending(path: "record.json")
    let publication = MockReplacedPublication(victim: victim.path)
    try AtomicRecordFile(url: target, publishing: publication).write(
      Data("ours".utf8),
      exclusively: exclusive,
    )
    #expect(try Data(contentsOf: victim) == Data("untouched".utf8))
    #expect(try FileManager.default
      .attributesOfItem(atPath: victim.path)[.posixPermissions] as? Int == 0o640)
    let written = root.url.appending(path: "written")
    #expect(try Data(contentsOf: written) == Data("ours".utf8))
    #expect(try FileManager.default
      .attributesOfItem(atPath: written.path)[.posixPermissions] as? Int == 0o600)
  }

  // @use-case:end records.store.atomic-writes-reject-redirected-parents#unit-tests.replacement-after-publication-cannot-redirect-permissions

  // @use-case:records.store.atomic-writes-reject-redirected-parents#unit-tests.a-redirected-directory-cannot-receive-a-write-or-permission-change
  @Test(arguments: ["record", "ledger"])
  func `a redirected directory cannot receive a write or permission change`(
    kind: String,
  ) async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let records: any RecordStoring = FileRecordStore(root: root.url)
    let output: any OutputStoring = FileOutputStore(root: root.url)
    try await records.create(RecordStage.record(id))
    try await output.create(id)
    let directory = root.url.appending(path: "dispatches/\(id.value)")
    let displaced = root.url.appending(path: "displaced")
    try FileManager.default.moveItem(at: directory, to: displaced)
    try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: displaced)
    let target = displaced.appending(path: kind == "record" ? "record.json" : "output.json")
    let before = try Data(contentsOf: target)
    #expect(chmod(target.path, 0o640) == 0)
    if kind == "record" {
      await #expect(throws: RecordStoreFailure.self) {
        try await records.continueWith("changed", for: id)
      }
    } else {
      await #expect(throws: OutputStoreFailure.self) { try await output.seal(id) }
    }
    #expect(try Data(contentsOf: target) == before)
    #expect(try FileManager.default
      .attributesOfItem(atPath: target.path)[.posixPermissions] as? Int == 0o640)
  }
  // @use-case:end records.store.atomic-writes-reject-redirected-parents#unit-tests.a-redirected-directory-cannot-receive-a-write-or-permission-change
}
