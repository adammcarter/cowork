import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.cancel.cancel-receives-correlated-result")
struct CancelReceivesCorrelatedResultTests {
  // @use-case:tools.cancel.cancel-receives-correlated-result#unit-tests.correlates
  @Test func correlates() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.status(ToolsRig.record))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_cancel" })
    #expect(await tool.call(arguments: ["id": .string(ToolsRig.id)]).value["isError"] == false)
    guard case let .cancelCorrelated(request, id) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing cancel")
      return
    }
    #expect(!request.isEmpty)
    #expect(id == ToolsRig.record.id)
  }

  // @use-case:end tools.cancel.cancel-receives-correlated-result#unit-tests.correlates

  // @use-case:tools.cancel.cancel-receives-correlated-result#unit-tests.real-cancel-and-unknown
  @Test func `real cancel and unknown`() async throws {
    let rig = try await WriteToolsRig.open()
    let launch = rig.stage.request(1)
    _ = try await rig.client.call(.startCorrelated(request: "start", launch: launch, row: "c"))
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_cancel" })
    let result = await tool.call(arguments: ["id": .string(launch.id.value)])
    #expect(result.value["isError"] == false)
    #expect(result.value["structuredContent"]["state"] == "cancelled")
    #expect(try await rig.stage.records.read(launch.id)?.completion != nil)
    #expect(await tool.call(arguments: ["id": .string(rig.stage.request(2).id.value)])
      .value["isError"] == true)
    await rig.close()
  }
  // @use-case:end tools.cancel.cancel-receives-correlated-result#unit-tests.real-cancel-and-unknown
}
