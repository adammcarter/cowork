import CoworkContract
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.arguments.closed-vocabularies-refuse-invalid-values")
struct ClosedVocabulariesRefuseInvalidValuesTests {
  // @use-case:tools.arguments.closed-vocabularies-refuse-invalid-values#unit-tests.refuses-before-asking
  @Test(arguments: [
    ["tool": "dispatch_status", "args": ["id": "bad", "aaa": true, "zzz": true]],
    ["tool": "dispatch_list", "args": ["scope": "global", "task": 123]],
    ["tool": "dispatch_list", "args": ["scope": "global", "workspace": true]],
    ["tool": "dispatch_list", "args": ["scope": nil]],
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

  // @use-case:end tools.arguments.closed-vocabularies-refuse-invalid-values#unit-tests.refuses-before-asking

  // @use-case:tools.arguments.closed-vocabularies-refuse-invalid-values#unit-tests.full-task-is-a-declared-detail
  @Test func `full task is a declared detail`() async {
    let rig = ToolsRig()
    let result = await rig.call("dispatch_status", arguments: [
      "id": JSON.string(ToolsRig.id),
      "detail": "with_full_task",
    ])
    #expect(result["error"] == .null)
    #expect(result["result"]["isError"] != true)
    // The standing ask is the configuration note's; it reads nothing of the dispatch.
    #expect(await rig.daemon.askNames == ["status", "conversationStatus", "configurationStanding"])
    await rig.close()
  }
  // @use-case:end tools.arguments.closed-vocabularies-refuse-invalid-values#unit-tests.full-task-is-a-declared-detail
}
