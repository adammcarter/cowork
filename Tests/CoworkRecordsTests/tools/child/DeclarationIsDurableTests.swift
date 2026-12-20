import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("tools.child.declaration-is-durable")
struct DeclarationIsDurableTests {
  // @use-case:tools.child.declaration-is-durable#unit-tests.durable-once
  @Test func `durable once`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store: any RecordStoring = FileRecordStore(root: root)
    let record = ToolsRig.record
    try await store.create(record)
    let report = DeclaredOutcome(outcome: .blocked, summary: "権限", deliverables: [])
    _ = try await store.converse(record.id, .declare(report))
    _ = try await FileRecordStore(root: root).converse(record.id, .declare(report))
    #expect(try await store.read(record.id)?.declaredOutcome == report)
    await #expect(throws: ConversationFailure.self) {
      _ = try await store.converse(
        record.id,
        .declare(DeclaredOutcome(outcome: .failed, summary: "different", deliverables: [])),
      )
    }
    try await store.end(record.id, with: Ending(state: .failed, at: Date()))
    await #expect(throws: ConversationFailure.self) { _ = try await store.converse(
      record.id,
      .declare(report),
    ) }
  }

  // @use-case:end tools.child.declaration-is-durable#unit-tests.durable-once

  // @use-case:tools.child.declaration-is-durable#unit-tests.invalid-declarations-never-persist
  @Test(arguments: [
    DeclaredOutcome(outcome: .running, summary: "", deliverables: []),
    DeclaredOutcome(
      outcome: .failed,
      summary: String(repeating: "a", count: 65537),
      deliverables: [],
    ),
    DeclaredOutcome(outcome: .failed, summary: "nul\u{0}", deliverables: []),
    DeclaredOutcome(
      outcome: .failed,
      summary: "",
      deliverables: Array(repeating: DeclaredDeliverable(name: "a", detail: "b"), count: 33),
    ),
  ])
  func `invalid declarations never persist`(_ report: DeclaredOutcome) async throws {
    let store: any RecordStoring = MemoryRecordStore()
    try await store.create(ToolsRig.record)
    await #expect(throws: ConversationFailure.invalidInput) {
      _ = try await store.converse(ToolsRig.record.id, .declare(report))
    }
    #expect(try await store.read(ToolsRig.record.id)?.declaredOutcome == nil)
  }

  // @use-case:end tools.child.declaration-is-durable#unit-tests.invalid-declarations-never-persist

  // @use-case:tools.child.declaration-is-durable#unit-tests.independent-stores-declare-once
  @Test(.soak) func `independent stores declare once`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileRecordStore(root: root)
    try await store.create(ToolsRig.record)
    let report = DeclaredOutcome(outcome: .failed, summary: "Same", deliverables: [])
    let clock = ManualClock()
    let declares = Task {
      try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0 ..< 32 {
          group.addTask { _ = try await FileRecordStore(root: root, clock: clock).converse(
            ToolsRig.record.id,
            .declare(report),
          ) }
        }
        try await group.waitForAll()
      }
    }

    // A store that loses the lock retries on the shared dial, which turns only
    // while one is parked there. On the wall clock, every retry also waited
    // its turn on a cooperative pool the whole test run shares: on a
    // three-core runner two or three retries came back seconds apart and
    // spent the lock's five seconds without the lock being held that long.
    #expect(await ticking(clock, by: .milliseconds(2)) {
      _ = await declares.result
      return !Task.isCancelled
    })
    try await declares.value
    #expect(try await store.read(ToolsRig.record.id)?.declaredOutcome == report)
  }
  // @use-case:end tools.child.declaration-is-durable#unit-tests.independent-stores-declare-once
}
