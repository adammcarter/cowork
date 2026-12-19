import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.worker.identity-and-handover", .timeLimit(.minutes(1)))
struct IdentityAndHandoverTests {
  // @use-case:binary.worker.identity-and-handover#unit-tests.launch-identity
  @Test func `launch identity`() async throws {
    try await Self.prove()
  }
  // @use-case:end binary.worker.identity-and-handover#unit-tests.launch-identity
}

private extension IdentityAndHandoverTests {
  static func prove() async throws {
    let stage = LaunchStage()
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": LaunchStage.minimalRow()],
      ),
      records: stage.records,
      output: stage.output,
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/bin/cowork-test",
      workerRouting: ["COWORK_CONFIG": "/temp/config", "COWORK_RECORDS": "/temp/records"],
      files: stage.files,
      clock: ManualClock(),
      identifying: MockStatedProcessIdentity(nil),
    )
    let handle = try await launcher.launch(stage.request(), as: "c")
    _ = try await handle.settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.environment["COWORK_DISPATCH_ID"] == stage.id.value)
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
    row.mcpArgs = ["--mcp", "{mcp_config}"]
    let handover = try ToolServerResolver(
      coworkExecutable: "/bin/cowork-test",
      builtInEnvironment: [
        "COWORK_DISPATCH_ID": stage.id.value,
        "COWORK_CONFIG": "/temp/config",
      ],
    )
    .resolve(
      [ToolServerRequest(name: "extra")],
      for: row,
      declared: ["extra": ToolServer(command: "/bin/echo", args: [])],
      values: TokenValues(),
      workspaceProvisioned: false,
    )
    #expect(handover.servers.first?.command == "/bin/cowork-test")
    #expect(handover.servers.first?.args == ["worker"])
    #expect(handover.servers.first?.environment["COWORK_CONFIG"] == "/temp/config")
  }
}
