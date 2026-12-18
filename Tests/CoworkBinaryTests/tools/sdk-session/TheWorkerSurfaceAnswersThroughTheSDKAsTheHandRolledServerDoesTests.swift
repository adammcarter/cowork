import CoworkConfig
import CoworkDaemon
import CoworkWorkers
import Foundation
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
    let command = try #require(
      try BinaryCommand.parseAsRoot(["worker", "--sdk"]) as? WorkerCommand,
    )
    let hello = Self.hello(environment: identity.map { ["COWORK_DISPATCH_ID": $0] } ?? [:])

    #expect(command.sdk)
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
    #expect(try (BinaryCommand.parseAsRoot(["worker"]) as? WorkerCommand)?.sdk == false)
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.identity-is-the-environment-s

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.only-an-sdk-session-s-workers-are-served-through-the-sdk
  @Test(arguments: [
    ([:], ["worker"]),
    (["COWORK_WORKER_SERVER": "sdk"], ["worker", "--sdk"]),
    (["COWORK_WORKER_SERVER": "SDK"], ["worker"]),
    (["COWORK_WORKER_SERVER": ""], ["worker"]),
  ] as [([String: String], [String])])
  func `the built-in server is started as the launching session states`(
    environment: [String: String],
    arguments: [String],
  ) throws {
    let handover = try Self.handover(statedBy: environment)

    #expect(handover.servers.first?.args == arguments)
    #expect(handover.servers.first?.command == "/bin/cowork-next")
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.only-an-sdk-session-s-workers-are-served-through-the-sdk

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-sdk-session-states-it
  @Test
  func `a session served through the SDK states it for its workers`() throws {
    let hello = Self.hello(environment: ["COWORK_SESSION": "one"])

    let stated = hello.launchingWorkersThroughSDK()

    #expect(try Self.handover(statedBy: stated.environment).servers.first?.args == [
      "worker",
      "--sdk",
    ])
    #expect(stated.origin == hello.origin)
    #expect(stated.environment["COWORK_SESSION"] == "one")
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-sdk-session-states-it

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-sdk-session-keeps-its-label
  @Test
  func `a session served through the SDK keeps the label its configuration read`() {
    let hello = Self.hello(
      environment: ["HOST_SESSION": "conversation-1"],
      lineage: "conversation-1",
    )

    let stated = hello.launchingWorkersThroughSDK()

    #expect(stated.origin.session == "conversation-1")
    #expect(stated.origin == hello.origin)
  }
  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-sdk-session-keeps-its-label
}

private extension TheWorkerSurfaceAnswersThroughTheSDKAsTheHandRolledServerDoesTests {
  static func hello(environment: [String: String], lineage: String? = nil) -> SessionHello {
    SessionHello(
      processID: 1,
      workingDirectory: "/work",
      environment: environment,
      recordsPath: "/records",
      configurationPath: "/config",
      build: "test",
      executablePath: "/bin/cowork-next",
      lineage: lineage,
    )
  }

  static func handover(statedBy environment: [String: String]) throws -> ToolServerHandover {
    var row = LaunchStage.minimalRow()
    row.mcpArgs = ["--mcp", "{mcp_config}"]
    return try ToolServerResolver(
      coworkExecutable: "/bin/cowork-next",
      builtInArguments: ResolvedToolServer.builtInArguments(statedBy: environment),
    )
    .resolve(
      [ToolServerRequest(name: "extra")],
      for: row,
      declared: ["extra": ToolServer(command: "/bin/echo", args: [])],
      values: TokenValues(),
      workspaceProvisioned: false,
    )
  }
}
