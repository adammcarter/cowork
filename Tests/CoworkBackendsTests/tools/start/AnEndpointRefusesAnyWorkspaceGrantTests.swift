import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.start.an-endpoint-refuses-any-workspace-grant")
struct AnEndpointRefusesAnyWorkspaceGrantTests {
  // @use-case:tools.start.an-endpoint-refuses-any-workspace-grant#unit-tests.a-provisioned-workspace-is-refused-by-name
  @Test func `a provisioned workspace is refused by name`() async throws {
    let stage = EndpointStage(body: Self.completion)
    await #expect(throws: LaunchRefusal.invalidChoice("provider.workspace_refused")) {
      _ = try await stage.launch(provisionWorkspace: true)
    }
    #expect(await stage.read().record == nil)
  }

  // @use-case:end tools.start.an-endpoint-refuses-any-workspace-grant#unit-tests.a-provisioned-workspace-is-refused-by-name

  // @use-case:tools.start.an-endpoint-refuses-any-workspace-grant#unit-tests.a-caller-granted-directory-is-refused-by-the-same-name
  @Test(arguments: ["/tmp/granted", "relative/place", ""])
  func `a caller granted directory is refused by the same name`(_ path: String) async throws {
    let stage = EndpointStage(body: Self.completion)
    await #expect(throws: LaunchRefusal.invalidChoice("provider.workspace_refused")) {
      _ = try await stage.launch(workspace: path)
    }
    // Nothing was created before the gate, so there is nothing to clean up after it.
    #expect(await stage.read().record == nil)
    #expect(await stage.requestCount() == 0)
  }

  // @use-case:end tools.start.an-endpoint-refuses-any-workspace-grant#unit-tests.a-caller-granted-directory-is-refused-by-the-same-name

  // @use-case:tools.start.an-endpoint-refuses-any-workspace-grant#unit-tests.a-dispatch-granted-nothing-is-admitted-and-runs-on-the-endpoint
  @Test func `a dispatch granted nothing is admitted and runs on the endpoint`() async throws {
    let stage = EndpointStage(body: Self.completion)
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .succeeded)
    #expect(record.launchFacts?.workspace == nil)
    #expect(record.launchFacts?.provisionedWorkspace == nil)
    #expect(await stage.requestCount() == 1)
  }
  // @use-case:end tools.start.an-endpoint-refuses-any-workspace-grant#unit-tests.a-dispatch-granted-nothing-is-admitted-and-runs-on-the-endpoint
}

private extension AnEndpointRefusesAnyWorkspaceGrantTests {
  static let completion = """
  {"choices":[{"message":{"role":"assistant","content":"answer"},"finish_reason":"stop"}]}
  """
}
