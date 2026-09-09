import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.arguments.closed_vocabularies_refuse_invalid_values
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.arguments.closed_vocabularies_refuse_invalid_values")
struct ClosedVocabulariesRefuseInvalidValuesTests {
  @Test(arguments: [
    ["tool": "dispatch_status", "args": ["id": "bad", "aaa": true, "zzz": true]],
    ["tool": "dispatch_list", "args": ["scope": "global", "task": "needle"]],
    ["tool": "dispatch_list", "args": ["scope": "global", "workspace": nil]],
    ["tool": "dispatch_tags", "args": ["scope": nil]],
    ["tool": "dispatch_status", "args": ["id": nil]],
    ["tool": "dispatch_status", "args": ["id": JSON.string(ToolsRig.id), "detail": false]],
  ] as [JSON])
  func `refuses before asking`(value: JSON) async {
    let rig = ToolsRig()
    let result = await rig.call(value["tool"].string ?? "", arguments: value["args"])
    #expect(result["result"]["isError"] == true)
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }

  @Test func `full task is a declared detail`() async {
    let rig = ToolsRig()
    let result = await rig.call("dispatch_status", arguments: [
      "id": JSON.string(ToolsRig.id),
      "detail": "with_full_task",
    ])
    #expect(result["result"]["isError"] == false)
    #expect(await rig.daemon.askNames == ["status", "conversationStatus"])
    await rig.close()
  }
}

//: @use-case:end tools.arguments.closed_vocabularies_refuse_invalid_values
