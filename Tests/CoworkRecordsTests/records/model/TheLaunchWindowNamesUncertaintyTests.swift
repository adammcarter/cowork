import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.model.the-launch-window-names-uncertainty")
struct TheLaunchWindowNamesUncertaintyTests {
  // @use-case:records.model.the-launch-window-names-uncertainty#unit-tests.the-window-is-its-own-state-and-ends-at-the-registered-spawn
  @Test func `the window is its own state and ends at the registered spawn`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let record = RecordStage.record(RecordStage.mint())
    try await store.create(record)
    #expect(try await store.authoriseLaunch(for: record.id))
    #expect(try await store.read(record.id)?.state == .launching)
    try await store.recordProcess(9001, startedAt: nil, for: record.id)
    #expect(try await store.read(record.id)?.state == .running)
  }

  // @use-case:end records.model.the-launch-window-names-uncertainty#unit-tests.the-window-is-its-own-state-and-ends-at-the-registered-spawn

  // @use-case:records.model.the-launch-window-names-uncertainty#unit-tests.a-second-authorisation-installs-nothing
  @Test func `a second authorisation installs nothing`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let record = RecordStage.record(RecordStage.mint(seed: 3))
    try await store.create(record)
    #expect(try await store.authoriseLaunch(for: record.id))
    let first = try #require(try await store.read(record.id)?.launchAuthorisedAt)
    #expect(try await store.authoriseLaunch(for: record.id) == false)
    #expect(try await store.read(record.id)?.launchAuthorisedAt == first)
  }

  // @use-case:end records.model.the-launch-window-names-uncertainty#unit-tests.a-second-authorisation-installs-nothing

  // @use-case:records.model.the-launch-window-names-uncertainty#unit-tests.only-the-three-endings-nobody-has-to-witness-may-end-the-window
  @Test(arguments: [
    (DispatchState.failed, true), (.cancelled, true), (.timedOut, true),
    (.succeeded, false), (.needsInput, false), (.blocked, false),
  ])
  func `only the three endings nobody has to witness may end the window`(
    _ state: DispatchState,
    _ allowed: Bool,
  ) async throws {
    #expect(DispatchState.launching.mayBecome(state) == allowed)
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let record = RecordStage.record(RecordStage.mint(seed: 11))
    try await store.create(record)
    _ = try await store.authoriseLaunch(for: record.id)
    let ending = Ending(state: state, at: Date())
    if allowed {
      try await store.end(record.id, with: ending)
      #expect(try await store.read(record.id)?.state == state)
    } else {
      await #expect(throws: RecordStoreFailure.self) {
        try await store.end(record.id, with: ending)
      }
      #expect(try await store.read(record.id)?.state == .launching)
    }
  }

  // @use-case:end records.model.the-launch-window-names-uncertainty#unit-tests.only-the-three-endings-nobody-has-to-witness-may-end-the-window

  // @use-case:records.model.the-launch-window-names-uncertainty#unit-tests.a-registered-spawn-is-the-only-route-to-running
  @Test func `a registered spawn is the only route to running`() async throws {
    let store: any RecordStoring = MemoryRecordStore()
    let record = RecordStage.record(RecordStage.mint(seed: 5))
    try await store.create(record)
    _ = try await store.authoriseLaunch(for: record.id)
    #expect(try await store.read(record.id)?.state == .launching)
    #expect(!DispatchState.launching.mayBecome(.queued))
    #expect(DispatchState.launching.mayBecome(.running))
  }
  // @use-case:end records.model.the-launch-window-names-uncertainty#unit-tests.a-registered-spawn-is-the-only-route-to-running
}
