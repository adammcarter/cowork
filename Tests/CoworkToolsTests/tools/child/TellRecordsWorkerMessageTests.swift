import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.child.tell-records-worker-message")
struct TellRecordsWorkerMessageTests {
  // @use-case:tools.child.tell-records-worker-message#unit-tests.records
  @Test func records() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.conversation(ConversationJournal()))
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "tell_parent" })
    #expect(await tool.call(arguments: [
      "level": "warn",
      "message": "héllo",
    ])
    .value["isError"] == false)
    guard case let .conversation(_, id, command) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing journal message")
      return
    }
    #expect(id == ToolsRig.record.id)
    #expect(command == .message("warn: héllo"))
  }

  // @use-case:end tools.child.tell-records-worker-message#unit-tests.records

  // @use-case:tools.child.tell-records-worker-message#unit-tests.missing-identity
  @Test func `missing identity`() async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(childTools(daemon: daemon, environment: [:]).first)
    #expect(await tool.call(arguments: [
      "level": "info",
      "message": "hello",
    ])
    .value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.child.tell-records-worker-message#unit-tests.missing-identity

  // @use-case:tools.child.tell-records-worker-message#unit-tests.journal-round-trip
  @Test func `journal round trip`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let tool = try #require(childTools(
      daemon: rig.client,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "tell_parent" })
    #expect(await tool.call(arguments: [
      "level": "info",
      "message": "Progress",
    ])
    .value["isError"] == false)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?
      .messages == [ConversationMessage(text: "info: Progress")])
    await rig.close()
  }

  // @use-case:end tools.child.tell-records-worker-message#unit-tests.journal-round-trip

  // @use-case:tools.child.tell-records-worker-message#unit-tests.invalid-levels
  @Test(arguments: [
    "",
    "unknown",
    "INFO",
  ]) func `invalid levels`(level: String) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    ).first { $0.name == "tell_parent" })
    #expect(await tool.call(arguments: [
      "level": .string(level),
      "message": "Hello",
    ])
    .value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }
  // @use-case:end tools.child.tell-records-worker-message#unit-tests.invalid-levels
}
