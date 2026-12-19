import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("conversations.questions.pending-retry-rejoins")
struct PendingRetryRejoinsTests {
  // @use-case:conversations.questions.pending-retry-rejoins#unit-tests.restarted-stores-rejoin
  @Test func `restarted stores rejoin`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileRecordStore(root: root)
    try await store.create(ToolsRig.record)
    _ = try await store.converse(ToolsRig.record.id, .ask("Which? 🌍"))
    let retried = try await FileRecordStore(root: root).converse(
      ToolsRig.record.id,
      .ask("Which? 🌍"),
    )
    #expect(retried.questions.count == 1)
    #expect(retried.pending?.number == 1)
    await #expect(throws: ConversationFailure.pendingQuestion) {
      _ = try await store.converse(ToolsRig.record.id, .ask("Different"))
    }
  }

  // @use-case:end conversations.questions.pending-retry-rejoins#unit-tests.restarted-stores-rejoin

  // @use-case:conversations.questions.pending-retry-rejoins#unit-tests.concurrent-retry
  @Test(.soak) func `concurrent retry`() async throws {
    let store = MemoryRecordStore()
    try await store.create(ToolsRig.record)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { _ = try await store.converse(ToolsRig.record.id, .ask("same")) }
      }
      try await group.waitForAll()
    }
    #expect(await store.read(ToolsRig.record.id)?.conversation?.questions.count == 1)
  }
  // @use-case:end conversations.questions.pending-retry-rejoins#unit-tests.concurrent-retry
}
