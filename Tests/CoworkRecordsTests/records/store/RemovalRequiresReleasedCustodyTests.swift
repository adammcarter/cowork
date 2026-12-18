import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("records.store.removal-requires-released-custody")
struct RemovalRequiresReleasedCustodyTests {
  // @use-case:records.store.removal-requires-released-custody#unit-tests.a-completed-record-cannot-be-removed-from-its-owner
  @Test func `a completed record cannot be removed from its owner`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    try await store.end(id, with: Ending(state: .succeeded, at: Date()))
    try await store.complete(id, with: Completion(at: Date(), processObserved: true))
    let claim = try await FileLock()
      .takeOwnership(at: root.url.appending(path: ".draining/\(id.value)").path)
    await #expect(throws: RecordStoreFailure.self) { try await store.remove(id) }
    #expect(try await store.read(id)?.completion != nil)
    await claim.release()
    if try await store.read(id) != nil {
      try await store.remove(id)
    }
    #expect(try await store.read(id) == nil)
  }

  // @use-case:end records.store.removal-requires-released-custody#unit-tests.a-completed-record-cannot-be-removed-from-its-owner

  // @use-case:records.store.removal-requires-released-custody#unit-tests.releasing-custody-also-releases-an-inherited-descriptor
  @Test func `releasing custody also releases an inherited descriptor`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    try await store.end(id, with: Ending(state: .succeeded, at: Date()))
    try await store.complete(id, with: Completion(at: Date(), processObserved: true))
    let path = root.url.appending(path: ".draining/run/\(id.value).lock")
    try FileManager.default.createDirectory(
      at: path.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    let descriptor = open(path.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    try #require(descriptor >= 0)
    try #require(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
    // dup models a descriptor copied by fork before CLOEXEC closes it. The
    // explicit owner release must unlock even while that alias still exists.
    let inherited = dup(descriptor)
    try #require(inherited >= 0)
    defer { close(inherited) }
    let claim: any LockHolding = HeldFile(path: path.path, descriptor: descriptor)
    await claim.release()
    try await store.remove(id)
    #expect(try await store.read(id) == nil)
  }
  // @use-case:end records.store.removal-requires-released-custody#unit-tests.releasing-custody-also-releases-an-inherited-descriptor
}
