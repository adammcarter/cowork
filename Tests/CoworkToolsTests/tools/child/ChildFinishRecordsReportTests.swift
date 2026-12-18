import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.child.child-finish-records-report")
struct ChildFinishRecordsReportTests {
  // @use-case:tools.child.child-finish-records-report#unit-tests.published-deliverables-shape-is-accepted-intact
  @Test(arguments: [0, 1, 32])
  func `published deliverables shape is accepted intact`(count: Int) async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.conversation(ConversationJournal()))
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "finish" })
    #expect(tool.schema["inputSchema"]["properties"]["deliverables"] == [
      "type": "array",
      "maxItems": 32,
      "items": [
        "type": "object",
        "properties": ["name": ["type": "string"], "detail": ["type": "string"]],
        "required": ["name", "detail"],
        "additionalProperties": false,
      ],
    ])
    let deliverable: JSON = ["name": "报告 🦉", "detail": "Written\npath\\report.md"]
    let result = await tool.call(arguments: [
      "outcome": "succeeded",
      "summary": "Done",
      "deliverables": .array(Array(repeating: deliverable, count: count)),
    ])
    #expect(result.value["isError"] == false)
    guard case let .declare(_, _, report) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing declaration")
      return
    }
    #expect(report.deliverables == Array(repeating: DeclaredDeliverable(
      name: "报告 🦉",
      detail: "Written\npath\\report.md",
    ), count: count))
  }

  // @use-case:end tools.child.child-finish-records-report#unit-tests.published-deliverables-shape-is-accepted-intact

  // @use-case:tools.child.child-finish-records-report#unit-tests.string-deliverables-name-the-expected-object-shape
  @Test func `string deliverables name the expected object shape`() async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "finish" })
    let result = await tool.call(arguments: [
      "outcome": "succeeded",
      "summary": "Done",
      "deliverables": ["{\"name\":\"report\",\"detail\":\"Written\"}"],
    ])
    #expect(result.value["isError"] == true)
    let message = try #require(result.value["content"][0]["text"].string)
    #expect(message.contains("object"))
    #expect(message.contains("exactly name and detail strings"))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.child.child-finish-records-report#unit-tests.string-deliverables-name-the-expected-object-shape

  // @use-case:tools.child.child-finish-records-report#unit-tests.records-report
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
      "outcome": "not_an_outcome",
      "summary": "Help",
      "deliverables": [],
    ]).value["isError"] == true)
    #expect(await daemon.recordedAsks.count == 1)
  }

  // @use-case:end tools.child.child-finish-records-report#unit-tests.records-report

  // @use-case:tools.child.child-finish-records-report#unit-tests.report-does-not-claim-process-ending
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
    #expect(record.declaredOutcome?.summary == "Missing access")
    await rig.close()
  }

  // @use-case:end tools.child.child-finish-records-report#unit-tests.report-does-not-claim-process-ending

  // @use-case:tools.child.child-finish-records-report#unit-tests.declaration-appears-in-status-and-wait
  @Test func `declaration appears in status and wait`() async throws {
    let rig = try await WriteToolsRig.open()
    var record = ToolsRig.record
    record.verdictRule = "declared_result"
    try await rig.stage.records.create(record)
    let finish = try #require(childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "finish" })
    let report = await finish.call(arguments: [
      "outcome": "needs_input",
      "summary": "Access",
      "deliverables": [["name": "Plan", "detail": "Written"]],
    ])
    #expect(report.value["isError"] == false)
    let tools = readTools(daemon: rig.client, session: "s")
    for name in ["dispatch_status", "dispatch_wait"] {
      let tool = try #require(tools.first { $0.name == name })
      let result = await tool.call(arguments: name == "dispatch_wait" ? [
        "id": .string(ToolsRig.id),
        "timeout_seconds": 0,
      ] : ["id": .string(ToolsRig.id)])
      #expect(result.value["structuredContent"]["declared-outcome"] == "needs_input")
      #expect(result.value["structuredContent"]["declared-summary"] == "Access")
    }
    await rig.close()
  }

  // @use-case:end tools.child.child-finish-records-report#unit-tests.declaration-appears-in-status-and-wait

  // @use-case:tools.child.child-finish-records-report#unit-tests.malformed-reports-never-mutate
  @Test(arguments: [
    JSON.null,
    ["plain string"],
    [["name": "missing detail"]],
    [["name": 3, "detail": "b"]],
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
  // @use-case:end tools.child.child-finish-records-report#unit-tests.malformed-reports-never-mutate
}
