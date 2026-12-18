import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.rendering.echoes-are-utf8-bounded")
struct EchoesAreUtf8BoundedTests {
  // @use-case:tools.rendering.echoes-are-utf8-bounded#unit-tests.echo-is-bounded
  @Test(arguments: ["a", "é", "🧑🏽‍💻"])
  func `echo is bounded`(unit: String) async {
    let rig = ToolsRig()
    let hostile = String(repeating: unit, count: 500)
    await rig.daemon.setResult(.failed(DaemonRefusal.requestMalformed(hostile).said))
    let response = await rig.call("dispatch_status", arguments: ["id": JSON.string(ToolsRig.id)])
    let text = response["result"]["content"][0]["text"].string ?? ""
    #expect(text.utf8.count <= 280)
    #expect(!text.contains(String(repeating: unit, count: 8)))
    #expect(!text.contains("�"))
    await rig.close()
  }

  // @use-case:end tools.rendering.echoes-are-utf8-bounded#unit-tests.echo-is-bounded

  // @use-case:tools.rendering.echoes-are-utf8-bounded#unit-tests.record-strings-are-bounded
  @Test func `record strings are bounded`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.tags(
      [LedgerTag(value: String(repeating: "é", count: 500), workers: 1)],
      refusals: [],
    ))
    let response = await rig.call("dispatch_tags", arguments: ["scope": "global"])
    let tag = response["result"]["structuredContent"]["tags"][0]["tag"].string ?? ""
    #expect(tag.utf8.count <= 256)
    #expect(tag.contains("[truncated]"))
    await rig.close()
  }
  // @use-case:end tools.rendering.echoes-are-utf8-bounded#unit-tests.record-strings-are-bounded
}
