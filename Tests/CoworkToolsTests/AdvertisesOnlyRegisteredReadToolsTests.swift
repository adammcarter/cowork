import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.discovery.advertises_only_registered_read_tools
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.discovery.advertises_only_registered_read_tools")
struct AdvertisesOnlyRegisteredReadToolsTests {
  @Test func `names and schemas`() async throws {
    let rig = ToolsRig()
    let response = await rig.request("tools/list")
    let tools = try #require(response["result"]["tools"].array)
    #expect(Set(tools.compactMap { $0["name"].string }) == Set([
      "dispatch_status", "dispatch_wait", "dispatch_list", "dispatch_tags",
    ]))
    for tool in tools {
      #expect(tool["inputSchema"]["additionalProperties"] == false)
      #expect(tool["annotations"]["readOnlyHint"] == true)
    }
    #expect(await rig.call("dispatch_start")["error"]["code"] == -32602)
    await rig.close()
  }

  @Test func `empty and extended registries`() async {
    let empty = ToolsRig(custom: [])
    #expect(await empty.request("tools/list")["result"]["tools"] == JSON.array([]))
    await empty.close()
    let extra = ToolsRig(custom: [MockEchoTool()])
    #expect(await extra
      .call("echo", arguments: ["value": "hello"])["result"]["structuredContent"]["value"] ==
      "hello")
    await extra.close()
  }
}

//: @use-case:end tools.discovery.advertises_only_registered_read_tools
