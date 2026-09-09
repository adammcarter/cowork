import CoworkDaemon
import CoworkToolKit

//: @use-case:tools.reply.reply_names_exactly_one_counter
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.reply.reply_names_exactly_one_counter")
struct ReplyNamesExactlyOneCounterTests {
  @Test(arguments: [true, false]) func routes(question: Bool) async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.conversation(ConversationJournal()))
    let tool = try #require(writeTools(daemon: daemon, session: "owner")
      .first { $0.name == "dispatch_reply" })
    let args: JSON = .object([
      "id": .string(ToolsRig.id),
      "message": "héllo",
      question ? "answers_question" : "expected_turn_id": 2,
    ])
    #expect(await tool.call(arguments: args).value["isError"] == false)
    guard case let .conversation(_, id, command) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing conversation")
      return
    }
    #expect(id == ToolsRig.record.id)
    #expect(command == (question ? .answer(number: 2, text: "héllo") : .reply(
      expected: 2,
      text: "héllo",
    )))
  }

  @Test(arguments: [
    JSON.object([:]),
    [
      "answers_question": 1,
      "expected_turn_id": 1,
    ],
    ["answers_question": 0],
    ["expected_turn_id": "latest"],
  ]) func refuses(counter: JSON) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_reply" })
    var fields = try #require(counter.object)
    fields["id"] = .string(ToolsRig.id)
    fields["message"] = "hello"
    #expect(await tool.call(arguments: .object(fields)).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  @Test func `storage failure is A fault`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.conversationRefused(.storage(.unreadable(
      ToolsRig.record.id,
      "damaged",
    ))))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_reply" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "message": "Hello",
      "answers_question": 1,
    ])
    #expect(result.value["content"][0]["text"].string?.hasPrefix("fault:") == true)
  }

  @Test func `actual question reply`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    _ = try await rig.client.call(.conversation(
      request: "question",
      id: ToolsRig.record.id,
      command: .ask("Which?"),
    ))
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_reply" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "answers_question": 2,
      "message": "Yes",
    ]).value["isError"] == true)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?.pending != nil)
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "answers_question": 1,
      "message": "Yes",
    ]).value["structuredContent"]["answer-delivery"] == "written")
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?.questions[0]
      .answer == "Yes")
    await rig.close()
  }
}

//: @use-case:end tools.reply.reply_names_exactly_one_counter
