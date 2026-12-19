import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("workers.parity.fallback-cwd-is-not-a-workspace-grant")
struct FallbackCwdIsNotAWorkspaceGrantTests {
  // @use-case:workers.parity.fallback-cwd-is-not-a-workspace-grant#unit-tests.null-and-omitted-workspace-use-cwd-without-granting-it
  @Test(arguments: [true, false])
  func `null and omitted workspace use cwd without granting it`(specified: Bool) async throws {
    let stage = LaunchStage()
    let request = LaunchRequest(
      id: stage.id,
      intent: "parity",
      origin: Origin(session: "s_original"),
      invocation: InvocationRequest(task: "brief"),
      workspaceSpecified: specified,
    )
    let hello = SessionHello(
      processID: 123,
      workingDirectory: "/session/cwd",
      environment: [:],
      recordsPath: "/unused",
      configurationPath: "/unused.toml",
      build: "test",
    )
    let stamped = SessionStamp(hello: hello).request(request)
    #expect(stamped.invocation.workspace == nil)
    var row = LaunchStage.minimalRow()
    row.workspaceArgs = ["--workspace", "{workspace}"]
    let configured = LaunchStage(row: row)
    _ = try await configured.launch(stamped).settled()
    let spec = try #require(await configured.spawner.specs.first)
    #expect(spec.arguments == ["-p", DenialRule.ahead(of: "brief")])
    #expect(spec.workingDirectory == "/session/cwd")
    #expect(await configured.records.read(stage.id)?.launchFacts?.workspace == nil)
  }
  // @use-case:end workers.parity.fallback-cwd-is-not-a-workspace-grant#unit-tests.null-and-omitted-workspace-use-cwd-without-granting-it
}
