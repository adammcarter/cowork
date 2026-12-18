import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.discovery.advertises-only-registered-read-tools")
struct AdvertisesOnlyRegisteredReadToolsTests {
  // @use-case:tools.discovery.advertises-only-registered-read-tools#unit-tests.names-and-schemas
  @Test func `names and schemas`() async throws {
    let rig = ToolsRig()
    let response = await rig.request("tools/list")
    let tools = try #require(response["result"]["tools"].array)
    #expect(Set(tools.compactMap { $0["name"].string }) == Set([
      "dispatch_status", "dispatch_list", "dispatch_tags",
    ]))
    for tool in tools {
      #expect(tool["inputSchema"]["additionalProperties"] == false)
      #expect(tool["annotations"]["readOnlyHint"] == true)
    }
    #expect(await rig.call("dispatch_start")["error"]["code"] == -32602)
    #expect(await rig.call("dispatch_wait")["error"]["code"] == -32602)
    await rig.close()
  }

  // @use-case:end tools.discovery.advertises-only-registered-read-tools#unit-tests.names-and-schemas

  // @use-case:tools.discovery.advertises-only-registered-read-tools#unit-tests.empty-and-extended-registries
  @Test func `empty and extended registries`() async {
    let empty = ToolsRig(custom: [])
    // A server with no tools has no tools capability, so it lists nothing.
    #expect(await empty.request("tools/list")["error"]["code"] == -32601)
    await empty.close()
    let extra = ToolsRig(custom: [MockEchoTool()])
    #expect(await extra
      .call("echo", arguments: ["value": "hello"])["result"]["structuredContent"]["value"] ==
      "hello")
    await extra.close()
  }
  // @use-case:end tools.discovery.advertises-only-registered-read-tools#unit-tests.empty-and-extended-registries
}
