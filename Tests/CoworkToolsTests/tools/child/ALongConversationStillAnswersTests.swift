import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.child.a-long-conversation-still-answers", .timeLimit(.minutes(1)))
struct ALongConversationStillAnswersTests {
  // @use-case:tools.child.a-long-conversation-still-answers#unit-tests.a-conversation-that-fits-reads-as-before
  @Test
  func `a conversation that fits its budget lists everything, oldest first, and says nothing more`()
    async throws
  {
    var journal = ConversationJournal()
    journal.messages = ["info: one", "info: two", "info: three"]
      .map { ConversationMessage(text: $0) }
    journal.questions = [
      QuestionExchange(number: 1, text: "First?", answer: "Yes"),
      QuestionExchange(number: 2, text: "Second?"),
    ]

    let answer = try await Self.read(MockConversationDaemon(journal: journal))
    let conversation = answer["structuredContent"]["conversation"]

    #expect(conversation["messages"].array?.map { $0["text"] } == [
      "info: one",
      "info: two",
      "info: three",
    ])
    #expect(conversation["questions"].array?.map { $0["text"] } == ["First?", "Second?"])
    #expect(conversation["observed-messages"] == 3)
    for absent in ["first-listed-message", "first-listed-question", "observed-questions"] {
      #expect(conversation.object?[absent] == nil)
    }
  }

  // @use-case:end tools.child.a-long-conversation-still-answers#unit-tests.a-conversation-that-fits-reads-as-before

  // @use-case:tools.child.a-long-conversation-still-answers#unit-tests.a-conversation-at-its-caps-still-answers
  @Test(arguments: zip(["\"", "\\"], ["with_full_task", "with_full_question"]))
  func `a conversation at its caps answers in full, newest first in, under a megabyte`(
    fill: String,
    detail: String,
  ) async throws {
    let whole = String(repeating: fill, count: 65536)
    var record = ToolsRig.record
    record.task = whole
    let daemon = MockConversationDaemon(record: record, journal: Self.capped(fill, open: whole))

    let reply = try await Self.reply(
      daemon,
      arguments: ["id": .string(ToolsRig.id), "detail": .string(detail)],
    )
    let answer = reply["result"]
    #expect(answer["isError"] != true)
    #expect(answer["content"][0]["text"].string?.contains("answer.too_large") == false)
    let conversation = answer["structuredContent"]["conversation"]
    let messages = try #require(conversation["messages"].array)
    let questions = try #require(conversation["questions"].array)
    let payload = detail == "with_full_task" ? "task" : "question"

    #expect(answer["structuredContent"]["id"] == .string(ToolsRig.id))
    #expect(try reply.bytes().count < Self.megabyte)
    #expect(answer["structuredContent"][payload].string == whole)
    for (list, first) in [(messages, "first-listed-message"), (
      questions,
      "first-listed-question",
    )] {
      let bytes = try list.map { try $0.bytes().count + 1 }.reduce(0, +)
      let largest = try list.map { try $0.bytes().count + 1 }.max() ?? 0
      #expect(bytes <= Self.budget)
      #expect(bytes + largest > Self.budget)
      #expect(conversation[first] == .integer(Int64(4096 - list.count + 1)))
    }
    #expect(conversation["observed-messages"] == 4096)
    #expect(conversation["observed-questions"] == 4096)
    #expect(messages.last?["text"].string?.hasPrefix("info: last") == true)
    #expect(questions.dropLast().last?["text"].string?.hasPrefix("last") == true)
    #expect(conversation["question"]["number"] == 4096)
  }

  // @use-case:end tools.child.a-long-conversation-still-answers#unit-tests.a-conversation-at-its-caps-still-answers

  // @use-case:tools.child.a-long-conversation-still-answers#unit-tests.the-budget-is-bytes-not-items
  @Test
  func `text that doubles when rendered lists fewer items in the same budget`() async throws {
    let plain = try await Self.read(MockConversationDaemon(journal: Self.capped(
      "a",
      open: "Which?",
      atCaps: false,
    )))
    let quoted = try await Self.read(MockConversationDaemon(journal: Self.capped(
      "\"",
      open: "Which?",
      atCaps: false,
    )))
    let plainCount = try #require(plain["structuredContent"]["conversation"]["messages"].array?
      .count)
    let quotedCount = try #require(quoted["structuredContent"]["conversation"]["messages"].array?
      .count)

    #expect(quotedCount < plainCount)
    #expect(quotedCount > 0)
  }

  // @use-case:end tools.child.a-long-conversation-still-answers#unit-tests.the-budget-is-bytes-not-items

  // @use-case:tools.child.a-long-conversation-still-answers#unit-tests.unread-older-than-the-window-are-counted
  @Test
  func `unread messages older than the window are counted and the listing says where it starts`()
    async throws
  {
    let daemon = MockConversationDaemon(
      journal: Self.capped("\"", open: "Which?", atCaps: false),
      unreadMessages: 4096,
    )

    let conversation = try await Self.read(daemon)["structuredContent"]["conversation"]
    let first = try #require(conversation["first-listed-message"].integer)

    #expect(conversation["unread-messages"] == 4096)
    #expect(conversation["observed-messages"] == 4096)
    #expect(first > 1)
  }
  // @use-case:end tools.child.a-long-conversation-still-answers#unit-tests.unread-older-than-the-window-are-counted
}

private extension ALongConversationStillAnswersTests {
  /// The agreed budget for each list, in rendered JSON bytes.
  static let budget = 32 * 1024
  /// The figure a whole answer stays under, payload and both views included.
  static let megabyte = 1024 * 1024

  /// 4,096 messages of 65,529 bytes of `fill` after their level, and 4,096
  /// questions of 65,536 answered at the same length: every one at its cap,
  /// cut by its excerpt. Each list shares one string, so the journal costs one
  /// copy of each text. The newest message and answered question say `last`;
  /// the open question is `open`. Not `atCaps`, every text is 300 bytes: cut
  /// and rendered exactly as at the caps, but quick to excerpt, for a test
  /// about the window rather than the ceiling.
  static func capped(_ fill: String, open: String, atCaps: Bool = true) -> ConversationJournal {
    let bulk = String(repeating: fill, count: atCaps ? 65529 : 300)
    let asked = String(repeating: fill, count: atCaps ? 65536 : 300)
    var journal = ConversationJournal()
    journal.messages = Array(repeating: ConversationMessage(text: "info: " + bulk), count: 4095)
      + [ConversationMessage(text: "info: last" + bulk.dropLast(4))]
    journal.questions = (1 ... 4094)
      .map { QuestionExchange(number: $0, text: asked, answer: asked) }
      + [QuestionExchange(number: 4095, text: "last" + asked.dropLast(4), answer: asked)]
      + [QuestionExchange(number: 4096, text: open)]
    return journal
  }

  static func read(_ daemon: MockConversationDaemon) async throws -> JSON {
    try await reply(daemon, arguments: ["id": .string(ToolsRig.id)])["result"]
  }

  static func reply(_ daemon: MockConversationDaemon, arguments: JSON) async throws -> JSON {
    let parent = ToolsRig(custom: readTools(daemon: daemon, session: "s"))
    let reply = await parent.call("dispatch_status", arguments: arguments)
    await parent.close()
    return reply
  }
}
