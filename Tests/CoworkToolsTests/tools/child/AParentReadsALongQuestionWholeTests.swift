import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.child.a-parent-reads-a-long-question-whole", .timeLimit(.minutes(1)))
struct AParentReadsALongQuestionWholeTests {
  // @use-case:tools.child.a-parent-reads-a-long-question-whole#unit-tests.cut-question-reads-whole-through-the-named-call
  @Test(arguments: [
    String(repeating: "a", count: 257),
    String(repeating: "a", count: 65536),
    String(repeating: "\u{1b}", count: 100),
    String(repeating: "🦉e\u{301}\n\\literal\t\u{1b}\u{202e}", count: 1000) + "THE END",
  ])
  func `a cut question says so and comes back byte for byte through the call it names`(
    question: String,
  ) async throws {
    let (status, whole) = try await Self.asked(question)
    let conversation = status["conversation"]
    let rest = try #require(status["question-rest"].string)
    let named = try JSONDecoder().decode(JSON.self, from: Data(rest.utf8))

    for read in [conversation["question"], conversation["questions"][0]] {
      #expect(read["text-bytes"] == .integer(Int64(question.utf8.count)))
      #expect(read["text-truncated"] == true)
      #expect(read["text"].string?.hasSuffix("…[truncated]") == true)
      #expect(read["text"].string.map { $0.utf8.count <= 256 } == true)
    }
    #expect(named["tool"] == "dispatch_status")
    #expect(named["arguments"]["detail"] == "with_full_question")
    #expect(whole["question"].string?.utf8.elementsEqual(question.utf8) == true)
  }

  // @use-case:end tools.child.a-parent-reads-a-long-question-whole#unit-tests.cut-question-reads-whole-through-the-named-call

  // @use-case:tools.child.a-parent-reads-a-long-question-whole#unit-tests.short-question-has-no-rest
  @Test(arguments: [
    "Which?",
    String(repeating: "a", count: 255),
    String(repeating: "a", count: 256),
  ])
  func `a question that fits its excerpt says so and names no rest`(question: String) async throws {
    let (status, _) = try await Self.asked(question)
    let read = status["conversation"]["question"]

    #expect(read["text"].string == question)
    #expect(read["text-bytes"] == .integer(Int64(question.utf8.count)))
    #expect(read["text-truncated"] == false)
    #expect(status["conversation"]["questions"][0]["text-truncated"] == false)
    #expect(status["question-rest"] == .null)
  }

  // @use-case:end tools.child.a-parent-reads-a-long-question-whole#unit-tests.short-question-has-no-rest

  // @use-case:tools.child.a-parent-reads-a-long-question-whole#unit-tests.task-result-says-the-same
  @Test
  func `a task that ended on a cut question says the same facts and names the same call`()
    async throws
  {
    let question = String(repeating: "a", count: 65536)
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
    let created = await rig.call("dispatch_start", arguments: [
      "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
    ])
    let id = try #require(Self.task(created)["taskId"].string)
    await daemon.asked("readTask", times: 1)
    await daemon.reckon(.askedItsCaller(number: 1, text: question))
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)
    await rig.close()
    let answer = finished["result"]["structuredContent"]
    let rest = try #require(answer["question-rest"].string)
    let named = try JSONDecoder().decode(JSON.self, from: Data(rest.utf8))

    #expect(answer["wait"]["question"]["text-bytes"] == 65536)
    #expect(answer["wait"]["question"]["text-truncated"] == true)
    #expect(named["tool"] == "dispatch_status")
    #expect(named["arguments"]["id"] == .string(MockTaskDaemon.dispatch.value))
    #expect(named["arguments"]["detail"] == "with_full_question")
  }
  // @use-case:end tools.child.a-parent-reads-a-long-question-whole#unit-tests.task-result-says-the-same
}

private extension AParentReadsALongQuestionWholeTests {
  /// A worker asks `question` through ask_parent; its parent then reads the
  /// dispatch's status, and makes the call the status names for the rest, or
  /// the full-question read when it names none.
  static func asked(_ question: String) async throws -> (status: JSON, whole: JSON) {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let worker = ToolsRig(custom: childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ))
    let parent = ToolsRig(custom: readTools(daemon: rig.client, session: "s"))
    await worker.sendCall("ask_parent", id: "question", arguments: ["question": .string(question)])
    #expect(await rig.stage.records.records.until {
      $0.read(ToolsRig.record.id)?.conversation?.pending != nil
    })
    let status = await parent.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let fields = status["result"]["structuredContent"]
    var named: JSON = ["tool": "dispatch_status", "arguments": [
      "id": .string(ToolsRig.id), "detail": "with_full_question",
    ]]
    if let rest = fields["question-rest"].string {
      named = try JSONDecoder().decode(JSON.self, from: Data(rest.utf8))
    }
    let whole = try await parent.call(
      #require(named["tool"].string),
      arguments: named["arguments"],
    )
    _ = try await rig.client.call(.conversation(
      request: "answer", id: ToolsRig.record.id, command: .answer(number: 1, text: "Yes"),
    ))
    _ = await worker.response(id: "question")
    await parent.close()
    await worker.close()
    await rig.close()
    return (fields, whole["result"]["structuredContent"])
  }

  /// The task a reply made, wherever the revision puts it; null when none.
  static func task(_ reply: JSON) -> JSON {
    let result = reply["result"]
    if result["task"] != .null {
      return result["task"]
    }
    return result["taskId"] == .null ? .null : result
  }
}
