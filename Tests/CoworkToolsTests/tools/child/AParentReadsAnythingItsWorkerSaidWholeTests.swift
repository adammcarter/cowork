import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.child.a-parent-reads-anything-its-worker-said-whole", .timeLimit(.minutes(1)))
struct AParentReadsAnythingItsWorkerSaidWholeTests {
  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.every-listed-message-says-its-number-and-length
  @Test(arguments: Self.texts)
  func `every listed message says its number, its length and whether it was cut`(
    text: String,
  ) async throws {
    let journal = Self.journal(["info: first", text])

    let listed = try await Self
      .status(MockConversationDaemon(journal: journal))["conversation"]["messages"][1]

    #expect(listed["number"] == 2)
    #expect(listed["text-bytes"] == .integer(Int64(text.utf8.count)))
    #expect(listed["text-truncated"] == .bool(text.utf8.count > 256 || text.contains("\u{1b}")))
    #expect(listed["text"].string.map { $0.utf8.count <= 256 } == true)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.every-listed-message-says-its-number-and-length

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-message-comes-back-whole-by-its-number
  @Test(arguments: Self.texts)
  func `a message comes back byte for byte by its number`(text: String) async throws {
    let daemon = MockConversationDaemon(journal: Self.journal(["info: first", text, "info: after"]))

    let whole = try await Self.status(daemon, ["detail": "with_full_message", "message": 2])

    #expect(whole["message"].string?.utf8.elementsEqual(text.utf8) == true)
    #expect(whole.object?["question-rest"] == nil)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-message-comes-back-whole-by-its-number

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-refusal-note-comes-back-whole
  @Test
  func `a refusal note comes back whole, tool and reason in its text`() async throws {
    let denial = ConversationMessage.denial(
      tool: "mcp__" + String(repeating: "t", count: 300),
      reason: String(repeating: "because ", count: 100) + "END",
    )
    var journal = ConversationJournal()
    journal.messages = [denial]

    let whole = try await Self.status(
      MockConversationDaemon(journal: journal),
      ["detail": "with_full_message", "message": 1],
    )

    #expect(whole["message"].string == denial.text)
    #expect(whole["message"].string?.hasSuffix("END") == true)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-refusal-note-comes-back-whole

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.an-answered-question-comes-back-whole-while-another-is-open
  @Test
  func `an answered long question comes back whole by its number while a later one is open`()
    async throws
  {
    let long = String(repeating: "🦉e\u{301}\"\\", count: 5000) + "THE END"
    var journal = ConversationJournal()
    journal.questions = [
      QuestionExchange(number: 1, text: long, answer: "Yes"),
      QuestionExchange(number: 2, text: "Which?"),
    ]
    let daemon = MockConversationDaemon(journal: journal)

    let answered = try await Self.status(daemon, ["detail": "with_full_question", "question": 1])
    let open = try await Self.status(daemon, ["detail": "with_full_question"])

    #expect(answered["question"].string?.utf8.elementsEqual(long.utf8) == true)
    #expect(open["question"] == "Which?")
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.an-answered-question-comes-back-whole-while-another-is-open

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-read-whole-answer-names-no-pointer-to-itself
  @Test(arguments: [
    ["detail": "with_full_question"],
    ["detail": "with_full_question", "question": 1],
  ] as [JSON])
  func `reading the open question whole names no question-rest pointing back at itself`(
    arguments: JSON,
  ) async throws {
    let long = String(repeating: "a", count: 65536)
    var journal = ConversationJournal()
    journal.questions = [QuestionExchange(number: 1, text: long)]
    let daemon = MockConversationDaemon(journal: journal)

    let plain = try await Self.status(daemon)
    let whole = try await Self.status(daemon, arguments)

    #expect(plain["question-rest"].string != nil)
    #expect(whole["question"].string == long)
    #expect(whole.object?["question-rest"] == nil)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-read-whole-answer-names-no-pointer-to-itself

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.numbers-stay-as-messages-arrive
  @Test
  func `a message keeps its number as later messages arrive`() async throws {
    let daemon = MockConversationDaemon(journal: Self.journal([
      "info: one",
      "info: two",
      "info: three",
    ]))

    let before = try await Self.status(daemon, ["detail": "with_full_message", "message": 2])
    for count in 4 ... 9 {
      await daemon.append(ConversationMessage(text: "info: \(count)"))
    }
    let after = try await Self.status(daemon, ["detail": "with_full_message", "message": 2])
    let listed = try #require(after["conversation"]["messages"].array)

    #expect(before["message"] == "info: two")
    #expect(after["message"] == "info: two")
    #expect(listed.map(\.["number"]) == (1 ... 9).map { .integer(Int64($0)) })
    #expect(listed[1]["text"] == "info: two")
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.numbers-stay-as-messages-arrive

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-message-outside-the-window-comes-back-whole
  @Test
  func `message 1 of 4,096 comes back whole though the listing starts long after it`()
    async throws
  {
    let first = "info: " + String(repeating: "\"", count: 65529)
    var journal = ConversationJournal()
    journal.messages = [ConversationMessage(text: first)]
      + Array(
        repeating: ConversationMessage(text: "info: " + String(repeating: "\"", count: 300)),
        count: 4095,
      )
    let daemon = MockConversationDaemon(journal: journal)

    let whole = try await Self.status(daemon, ["detail": "with_full_message", "message": 1])
    let listed = try #require(whole["conversation"]["messages"].array)

    #expect(whole["message"].string == first)
    #expect(listed.first?["number"] != 1)
    #expect(whole["conversation"]["first-listed-message"].integer.map { $0 > 1 } == true)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-message-outside-the-window-comes-back-whole

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.an-ended-dispatch-reads-by-number-and-has-nothing-open
  @Test
  func `an ended dispatch still reads by number, and has no open question to return`()
    async throws
  {
    let long = String(repeating: "a", count: 65536)
    var journal = Self.journal(["info: one", "info: " + long])
    journal.questions = [QuestionExchange(number: 1, text: long)]
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: record.startedAt, exitStatus: 0)
    let daemon = MockConversationDaemon(record: record, journal: journal)

    let message = try await Self.status(daemon, ["detail": "with_full_message", "message": 2])
    let question = try await Self.status(daemon, ["detail": "with_full_question", "question": 1])
    let open = try await Self.status(daemon, ["detail": "with_full_question"])

    #expect(message["message"].string == "info: " + long)
    #expect(question["question"].string == long)
    #expect(open.object?["question"] == .null)
    for answer in [message, question, open] {
      #expect(answer.object?["question-rest"] == nil)
    }
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.an-ended-dispatch-reads-by-number-and-has-nothing-open

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.nothing-open-says-null-while-running
  @Test
  func `a running dispatch with no open question answers with_full_question with a null question`()
    async throws
  {
    var journal = ConversationJournal()
    journal.questions = [QuestionExchange(number: 1, text: "Done?", answer: "Yes")]

    let answer = try await Self.status(
      MockConversationDaemon(journal: journal),
      ["detail": "with_full_question"],
    )

    #expect(answer.object?["question"] == .null)
    #expect(answer["state"].string != nil)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.nothing-open-says-null-while-running

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-wrong-number-is-refused-with-its-own-word
  @Test(arguments: Self.refusals)
  func `a wrong number is refused with its own word`(arguments: JSON, word: String) async throws {
    let daemon = MockConversationDaemon(journal: Self.journal(["info: one", "info: two"]))
    var call = arguments.object ?? [:]
    call["id"] = .string(ToolsRig.id)

    let reply = try await Self.reply(daemon, .object(call))

    #expect(reply["isError"] == true)
    #expect(reply["content"][0]["text"].string?.hasPrefix("refused: " + word + ":") == true)
  }
  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#unit-tests.a-wrong-number-is-refused-with-its-own-word
}

private extension AParentReadsAnythingItsWorkerSaidWholeTests {
  static let texts = [
    String(repeating: "a", count: 255),
    String(repeating: "a", count: 256),
    String(repeating: "a", count: 257),
    "info: " + String(repeating: "a", count: 65529),
    String(repeating: "🦉e\u{301}\n\\literal\t\u{1b}\u{202e}\"", count: 1000) + "THE END",
  ]

  static let refusals: [(JSON, String)] = [
    (["detail": "with_full_message", "message": 3], "message.unknown"),
    (["detail": "with_full_question", "question": 1], "question.unknown"),
    (["message": 1], "detail.stray_number"),
    (["detail": "status_only", "question": 1], "detail.stray_number"),
    (["detail": "with_full_task", "message": 1], "detail.stray_number"),
    (["detail": "with_full_question", "message": 1], "detail.stray_number"),
    (["detail": "with_full_message", "question": 1], "detail.stray_number"),
    (["detail": "with_full_message"], "detail.number_missing"),
    (["detail": "with_full_message", "message": 0], "argument.not_a_counter"),
    (["detail": "with_full_message", "message": -1], "argument.not_a_counter"),
    (["detail": "with_full_message", "message": .number(1.5)], "argument.not_a_counter"),
    (["detail": "with_full_message", "message": "1"], "argument.not_a_counter"),
    (["detail": "with_full_question", "question": 0], "argument.not_a_counter"),
  ]

  static func journal(_ messages: [String]) -> ConversationJournal {
    var journal = ConversationJournal()
    journal.messages = messages.map { ConversationMessage(text: $0) }
    return journal
  }

  /// The structured answer to a dispatch_status call with `arguments` beside the id.
  static func status(
    _ daemon: MockConversationDaemon,
    _ arguments: JSON = [:],
  ) async throws -> JSON {
    var call = arguments.object ?? [:]
    call["id"] = .string(ToolsRig.id)
    let reply = try await reply(daemon, .object(call))
    try #require(reply["isError"] != true)
    return reply["structuredContent"]
  }

  static func reply(_ daemon: MockConversationDaemon, _ arguments: JSON) async throws -> JSON {
    let parent = ToolsRig(custom: readTools(daemon: daemon, session: "s"))
    let reply = await parent.call("dispatch_status", arguments: arguments)
    await parent.close()
    return reply["result"]
  }
}
