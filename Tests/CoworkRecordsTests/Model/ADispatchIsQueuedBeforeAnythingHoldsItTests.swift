//: @use-case:records.model.a_dispatch_is_queued_before_anything_holds_it
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.model.a_dispatch_is_queued_before_anything_holds_it")
struct ADispatchIsQueuedBeforeAnythingHoldsItTests {
  @Test func `a written record is queued until a spawn is registered`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let record = WaitStage.record(WaitStage.mint())
    try await store.create(record)
    #expect(try await store.read(record.id)?.state == .queued)
    try await store.recordProcess(4242, startedAt: nil, for: record.id)
    #expect(try await store.read(record.id)?.state == .running)
  }

  @Test func `starting is one way`() {
    #expect(DispatchState.queued.mayBecome(.running))
    #expect(DispatchState.queued.mayBecome(.failed))
    #expect(!DispatchState.queued.mayBecome(.queued))
    #expect(!DispatchState.running.mayBecome(.queued))
    #expect(!DispatchState.succeeded.mayBecome(.queued))
    #expect(!DispatchState.queued.isEnding)
    #expect(!DispatchState.launching.isEnding)
    #expect(DispatchState.queued.rawValue == "queued")
  }

  @Test func `a queued dispatch ends failed and never claimed a worker`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let record = WaitStage.record(WaitStage.mint(seed: 7))
    try await store.create(record)
    try await store.end(record.id, with: Ending(state: .failed, at: Date(), reason: "no worker"))
    let read = try #require(try await store.read(record.id))
    #expect(read.state == .failed)
    #expect(read.pid == nil)
  }

  @Test func `a historical record with no spawn evidence is not queued`() throws {
    let legacy = try #require(DispatchID("d_" + UUID().uuidString))
    var record = WaitStage.record(legacy)
    record.pid = nil
    #expect(record.state == .running)
  }
}

//: @use-case:end records.model.a_dispatch_is_queued_before_anything_holds_it
