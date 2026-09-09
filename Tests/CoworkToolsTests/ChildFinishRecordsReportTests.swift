import CoworkDaemon
import CoworkToolKit

//: @use-case:tools.child.child_finish_records_report
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.child.child_finish_records_report")
struct ChildFinishRecordsReportTests {
  @Test func `records report`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.conversation(ConversationJournal()))
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "finish" })
    #expect(await tool.call(arguments: [
      "outcome": "succeeded",
      "summary": "Done",
      "deliverables": [],
    ]).value["isError"] == false)
    #expect(await tool.call(arguments: [
      "outcome": "needs_input",
      "summary": "Help",
      "deliverables": [],
    ]).value["isError"] == true)
    #expect(await daemon.recordedAsks.count == 1)
  }

  @Test func `report does not claim process ending`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let tool = try #require(childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "finish" })
    let result = await tool.call(arguments: [
      "outcome": "blocked",
      "summary": "Missing access",
      "deliverables": [],
    ])
    #expect(result.value["structuredContent"]["settled"] == false)
    let record = try #require(try await rig.stage.records.read(ToolsRig.record.id))
    #expect(record.ending == nil)
    #expect(record.conversation?.messages.first?.contains("Missing access") == true)
    await rig.close()
  }

  @Test(arguments: [
    JSON.array(Array(repeating: [
      "name": "a",
      "detail": "b",
    ], count: 33)),
    [[
      "name": "a",
      "detail": "b",
      "command": "bad",
    ]],
    [[
      "name": "a",
      "detail": 3,
    ]],
  ])
  func `malformed reports never mutate`(deliverables: JSON) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "finish" })
    #expect(await tool.call(arguments: [
      "outcome": "succeeded",
      "summary": "Done",
      "deliverables": deliverables,
    ]).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }
}

//: @use-case:end tools.child.child_finish_records_report
