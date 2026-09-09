import CoworkDaemon

//: @use-case:tools.child.ask_waits_for_parent_answer
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.child.ask_waits_for_parent_answer")
struct AskWaitsForParentAnswerTests {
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
