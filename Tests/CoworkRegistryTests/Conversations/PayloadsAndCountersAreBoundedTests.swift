//: @use-case:conversations.hostile.payloads_and_counters_are_bounded
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.hostile.payloads_and_counters_are_bounded")
struct PayloadsAndCountersAreBoundedTests {
  @Test(arguments: [String(repeating: "x", count: 65537), "bad\u{0}text"])
  func `rejects text`(_ text: String) async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    await #expect(throws: ConversationFailure.invalidInput) {
      try await service.perform(.ask(text), for: id)
    }
    #expect(try await service.view(id).journal.questions.isEmpty)
  }

  @Test func boundaries() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.ask(String(repeating: "雪", count: 21845)), for: id)
    for number in [0, -1, Int.max] {
      await #expect(throws: ConversationFailure.invalidInput) {
        try await service.perform(.answer(number: number, text: ""), for: id)
      }
    }
  }

  @Test func `capacity and exact boundary`() throws {
    var journal = ConversationJournal()
    try journal.apply(.ask(String(repeating: "x", count: 65536)))
    #expect(journal.pending?.text.utf8.count == 65536)
    var full = ConversationJournal()
    full.messages = Array(repeating: ConversationMessage(text: ""), count: 4096)
    #expect(throws: ConversationFailure.capacity) { try full.apply(.message("one too many")) }
  }
}

//: @use-case:end conversations.hostile.payloads_and_counters_are_bounded
