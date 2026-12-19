import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.backends.backends-describe-loaded-configuration")
struct BackendsDescribeLoadedConfigurationTests {
  // @use-case:tools.backends.backends-describe-loaded-configuration#unit-tests.asks-daemon
  @Test func `asks daemon`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.backends(BackendsListing(rows: [])))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_list" })
    #expect(await tool.call(arguments: [:]).value["isError"] == false)
    guard case .backends = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing backend ask")
      return
    }
  }

  // @use-case:end tools.backends.backends-describe-loaded-configuration#unit-tests.asks-daemon

  // @use-case:tools.backends.backends-describe-loaded-configuration#unit-tests.loaded-snapshot
  @Test func `loaded snapshot`() async throws {
    let rig = try await WriteToolsRig.open()
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "backend_list" })
    let result = await tool.call(arguments: [:])
    #expect(result.value["isError"] == false)
    #expect(result.value["structuredContent"]["backends"][0]["id"] == "c")
    #expect(result.value["structuredContent"]["backends"][0]["executable"] == nil)
    #expect(await tool.call(arguments: ["backend": "missing"]).value["isError"] == true)
    await rig.close()
  }
  // @use-case:end tools.backends.backends-describe-loaded-configuration#unit-tests.loaded-snapshot
}
