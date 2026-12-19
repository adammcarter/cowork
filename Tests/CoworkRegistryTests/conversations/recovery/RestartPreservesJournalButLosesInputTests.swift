import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.recovery.restart-preserves-journal-but-loses-input")
struct RestartPreservesJournalButLosesInputTests {
  // @use-case:conversations.recovery.restart-preserves-journal-but-loses-input#unit-tests.disk-recovery
  @Test func `disk recovery`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = FileRecordStore(root: root)
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    let first = conversations(records: records)
    await first.attach(MemoryConversationInput(), to: id)
    _ = try await first.perform(.begin, for: id)
    _ = try await first.perform(.awaitTurn(1), for: id)
    _ = try await first.perform(.ask("survive"), for: id)
    let recovered = conversations(records: FileRecordStore(root: root))
    #expect(await recovered.question(for: id)?.text == "survive")
    _ = try await recovered.perform(.answer(number: 1, text: "yes"), for: id)
    #expect(try await first.view(id).journal.questions.last?.answer == "yes")
    for command in [ConversationCommand.reply(expected: 1, text: "no"), .finish(expected: 1)] {
      await #expect(throws: ConversationFailure.driverLost) {
        try await recovered.perform(command, for: id)
      }
    }
    #expect(try await recovered.view(id).journal.turn == 1)
  }
  // @use-case:end conversations.recovery.restart-preserves-journal-but-loses-input#unit-tests.disk-recovery
}
