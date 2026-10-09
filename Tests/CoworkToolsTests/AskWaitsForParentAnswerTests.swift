import CoworkDaemon

//: @use-case:tools.child.ask_waits_for_parent_answer
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.child.ask_waits_for_parent_answer")
struct AskWaitsForParentAnswerTests {
  @Test(arguments: [
    "Yes",
    String(repeating: "a", count: 255),
    String(repeating: "a", count: 256),
    String(repeating: "a", count: 257),
    String(repeating: "a", count: 65536),
    String(repeating: "🦉e\u{301}\n\\literal\t\u{1b}", count: 1000) + "THE END",
  ])
  func `parent reply reaches the worker byte for byte`(answer: String) async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let handlers = childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ) + writeTools(daemon: rig.client, session: "s")
    let worker = ToolsRig(custom: handlers)
    _ = await worker.initialize()
    await worker.sendCall("ask_parent", id: "question", arguments: ["question": "Which?"])
    #expect(await eventually {
      await (try? rig.stage.records.read(ToolsRig.record.id)?.conversation?.pending) != nil
    })
    let sent = await worker.call("dispatch_reply", arguments: [
      "id": .string(ToolsRig.id), "answers_question": 1, "message": .string(answer),
    ])
    let delivered = await worker.response(id: "question")["result"]
    let stored = try await rig.stage.records.read(ToolsRig.record.id)?
      .conversation?.questions.first?.answer
    await worker.close()
    await rig.close()

    #expect(sent["result"]["isError"] == false)
    #expect(stored?.utf8.elementsEqual(answer.utf8) == true)
    #expect(delivered["structuredContent"]["answer"].string?.utf8
      .elementsEqual(answer.utf8) == true)
    #expect(delivered["content"][0]["text"].string?.utf8.elementsEqual(
      "answer: \(answer)\nquestion-id: 1".utf8,
    ) == true)
  }

  @Test func `oversized parent reply never becomes a partial answer`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    _ = try await rig.client.call(.conversation(
      request: "question", id: ToolsRig.record.id, command: .ask("Which?"),
    ))
    let reply = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_reply" })
    let result = await reply.call(arguments: [
      "id": .string(ToolsRig.id), "answers_question": 1,
      "message": .string(String(repeating: "a", count: 65537)),
    ])
    #expect(result.value["isError"] == true)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?
      .conversation?.questions.first?.answer == nil)
    await rig.close()
  }

  @Test func `waits for answer`() async throws {
    let daemon = MemoryToolDaemon()
    var journal = ConversationJournal()
    journal.questions = [QuestionExchange(number: 1, text: "Which?", answer: "Yes")]
    await daemon.setResult(.conversation(journal))
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "ask_parent" })
    #expect(await tool.call(arguments: ["question": "Which?"])
      .value["structuredContent"]["answer"] == "Yes")
  }

  @Test func `cancellation and retry preserve question`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let tool = try #require(childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "ask_parent" })
    let first = Task { await tool.call(arguments: ["question": "Choose?"]) }
    #expect(await eventually {
      await (try? rig.stage.records.read(ToolsRig.record.id)?.conversation?.pending) != nil
    })
    first.cancel()
    #expect(await first.value.value["isError"] == true)
    let retry = Task { await tool.call(arguments: ["question": "Choose?"]) }
    _ = try await rig.client.call(.conversation(
      request: "answer",
      id: ToolsRig.record.id,
      command: .answer(number: 1, text: "Yes"),
    ))
    #expect(await retry.value.value["structuredContent"]["answer"] == "Yes")
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?.questions
      .count == 1)
    await rig.close()
  }

  @Test(.soak) func `identical concurrent questions publish once`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let tool = try #require(childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "ask_parent" })
    let requests = (0 ..< 20)
      .map { _ in Task { await tool.call(arguments: ["question": "Choose?"]) } }
    #expect(await eventually {
      await (try? rig.stage.records.read(ToolsRig.record.id)?.conversation?.pending) != nil
    })
    _ = try await rig.client.call(.conversation(
      request: "answer",
      id: ToolsRig.record.id,
      command: .answer(number: 1, text: "Yes"),
    ))
    for request in requests {
      #expect(await request.value.value["structuredContent"]["answer"] == "Yes")
    }
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?.questions
      .count == 1)
    await rig.close()
  }
}

//: @use-case:end tools.child.ask_waits_for_parent_answer
