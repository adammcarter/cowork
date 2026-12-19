import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkWorkers
import Testing
import TestSupport
@testable import CoworkCLI

@Suite(
  "tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does",
)
struct TheWorkerSurfaceAnswersThroughTheSDKAsTheHandRolledServerDoesTests {
  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.identity-from-the-environment
  @Test(arguments: [nil, "", "not-a-dispatch"])
  func `a worker without a dispatch in its environment exits 78`(identity: String?) throws {
    let hello = Self.hello(environment: identity.map { ["COWORK_DISPATCH_ID": $0] } ?? [:])

    #expect(try BinaryCommand.parseAsRoot(["worker"]) is WorkerCommand)
    #expect {
      try BinaryRuntime.workerIdentity(of: hello, worker: true)
    } throws: { error in
      (error as? BinaryFailure)?.status == 78
    }
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.identity-from-the-environment

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.identity-is-the-environment-s
  @Test
  func `a worker is the dispatch its environment names`() throws {
    let hello = Self.hello(environment: ["COWORK_DISPATCH_ID": ToolsRig.id])

    #expect(try BinaryRuntime.workerIdentity(of: hello, worker: true) == ToolsRig.id)
    #expect(try BinaryRuntime.workerIdentity(of: hello, worker: false) == nil)
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.identity-is-the-environment-s

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.no-flag-selects-a-server
  @Test(arguments: [["stdio", "--sdk"], ["worker", "--sdk"]])
  func `no verb takes a flag that chooses which server answers`(arguments: [String]) {
    #expect(throws: (any Error).self) {
      try BinaryCommand.parseAsRoot(arguments)
    }
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.no-flag-selects-a-server

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.every-worker-is-started-as-worker
  @Test
  func `every worker's built-in server is started as plain worker`() throws {
    let handover = try Self.handover()

    #expect(handover.servers.first?.name == ResolvedToolServer.builtInName)
    #expect(handover.servers.first?.command == "/bin/cowork-test")
    #expect(handover.servers.first?.args == ["worker"])
  }
  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.every-worker-is-started-as-worker
}

private extension TheWorkerSurfaceAnswersThroughTheSDKAsTheHandRolledServerDoesTests {
  static func hello(environment: [String: String]) -> SessionHello {
    SessionHello(
      processID: 1,
      workingDirectory: "/work",
      environment: environment,
      recordsPath: "/records",
      configurationPath: "/config",
      build: "test",
      executablePath: "/bin/cowork-test",
    )
  }

  static func handover() throws -> ToolServerHandover {
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
    row.mcpArgs = ["--mcp", "{mcp_config}"]
    return try ToolServerResolver(coworkExecutable: "/bin/cowork-test")
      .resolve(
        [ToolServerRequest(name: "extra")],
        for: row,
        declared: ["extra": ToolServer(command: "/bin/echo", args: [])],
        values: TokenValues(),
        workspaceProvisioned: false,
      )
  }
}
