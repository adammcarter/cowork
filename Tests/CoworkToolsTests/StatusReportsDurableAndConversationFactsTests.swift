import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.status.status_reports_durable_and_conversation_facts
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.status.status_reports_durable_and_conversation_facts")
struct StatusReportsDurableAndConversationFactsTests {
  @Test func `record and conversation are read without showed`() async {
    let rig = ToolsRig()
    let result = await rig.call("dispatch_status", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(result["result"]["isError"] == false)
    #expect(result["result"]["structuredContent"]["id"] == JSON.string(ToolsRig.id))
    #expect(result["result"]["structuredContent"]["state"] == "running")
    #expect(result["result"]["structuredContent"]["conversation"]["turn"] == 3)
    #expect(result["result"]["structuredContent"]["conversation"]["unread-messages"] == 1)
    #expect(result["result"]["structuredContent"]["intent-display"] == "Read testing")
    #expect(result["result"]["structuredContent"]["conversation"]["questions"].array?.count == 1)
    #expect(await rig.daemon.askNames == ["status", "conversationStatus"])
    await rig.close()
  }

  @Test func `invalid and missing are refused`() async {
    let rig = ToolsRig()
    #expect(await rig
      .call("dispatch_status", arguments: ["id": "../bad"])["result"]["isError"] == true)
    await rig.daemon.setResult(.refused(.notFound(ToolsRig.record.id)))
    #expect(await rig
      .call(
        "dispatch_status",
        arguments: ["id": JSON.string(ToolsRig.id)],
      )["result"]["content"][0]["text"].string?
      .contains("refused:") == true)
    await rig.close()
  }

  @Test func `ended records do not invite replies to old questions`() async {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: record.startedAt, exitStatus: 0)
    record.completion = Completion(at: record.startedAt, processObserved: true)
    await rig.daemon.setResult(.status(record))
    let result = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    #expect(result["result"]["structuredContent"]["completed"] == true)
    #expect(result["result"]["structuredContent"]["state"] == "succeeded")
    #expect(result["result"]["structuredContent"]["conversation"]["expected_turn_id"] == nil)
    #expect(result["result"]["structuredContent"]["conversation"]["question"] == nil)
    await rig.close()
  }
}

//: @use-case:end tools.status.status_reports_durable_and_conversation_facts
