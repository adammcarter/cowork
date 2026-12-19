import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.continuation-launches-a-new-dispatch", .timeLimit(.minutes(1)))
struct ContinuationLaunchesANewDispatchTests {
  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.an-isolated-home-is-resumed-with-its-rollout
  @Test(arguments: [
    false,
    true,
  ])
  func `an isolated home is resumed with its rollout`(_ retain: Bool) async throws {
    let root = try TemporaryRoot()
    let configuration = Self.configuration()
    let records = FileRecordStore(root: root.url)
    // The successor says a thread only when it keeps the conversation going.
    let spawner = MockSpawner(scripts: [Self.threadOne, retain ? Self.threadOne : .init()])
    let launcher = Launcher(
      configuration: configuration,
      records: records,
      output: FileOutputStore(root: root.url),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
    let first = LaunchStage().request()
    let handle = try await launcher.launch(first, as: "c")
    #expect(try await handle.settled().state == .succeeded)
    #expect(try await records.read(first.id)?.continuation == "thread-one")
    let home = try #require(try await records.read(first.id)?.launchFacts?.isolatedHome)
    #expect(home.isPresent)
    // What the first worker leaves in its home is what a resume needs back.
    let rollout = URL(filePath: home.path).appending(path: "rollout")
    try Data("rollout".utf8).write(to: rollout)
    // Recovery cleanup after owner loss must honor the durable continuation too.
    _ = try await LaunchFileWriter(records: records).removeAll(for: first.id)
    #expect(home.isPresent)
    let next = LaunchRequest(
      id: RecordStage.mint(seed: 2),
      intent: "resume",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: retain ? "retain" : "next"),
    )
    let follow = try await records.followUp(first.id, request: next, configuration: configuration)
    #expect(try Data(contentsOf: rollout) == Data("rollout".utf8))
    let resumed = try await launcher.launch(follow.request, as: follow.row)
    #expect(follow.request.inheritedIsolatedHome == home)
    #expect(try await resumed.settled().state == .succeeded)
    let successor = try #require(await spawner.specs.last)
    #expect(successor.arguments.suffix(2) == ["resume", "thread-one"])
    #expect(successor.environment["CODEX_HOME"] == home.path)
    #expect(try await records.read(next.id)?.launchFacts?.isolatedHome == home)
    #expect(home.isPresent == retain)
    if retain {
      #expect(try Data(contentsOf: rollout) == Data("rollout".utf8))
    }
  }

  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.an-isolated-home-is-resumed-with-its-rollout

  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.a-followup-preserves-codex-and-claude-base-args-and-stdin
  @Test(arguments: [
    false,
    true,
  ])
  func `a followup preserves codex and claude base args and stdin`(_ codex: Bool) async throws {
    let root = try TemporaryRoot()
    let row = Self.resumeRow(codex: codex)
    let spawner = MockSpawner()
    let stage = DispatchStage()
    let predecessor = await stage.started()
    try await stage.records.continueWith("opaque/雪", for: predecessor)
    await stage.settle(predecessor, stage.ending(.succeeded))
    let task = "continue 雪\n$(do not execute)"
    let prepared = try await stage.records.followUp(predecessor, request: LaunchRequest(
      id: RecordStage.mint(seed: 2),
      intent: "real resume",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(
        task: task,
        model: "model",
        effort: "low",
        workspace: root.url.path,
      ),
      toolServers: [ToolServerRequest(name: "x")],
    ))
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["c": row],
      servers: ["x": ToolServer(command: "/bin/echo")],
    )
    let output: any OutputStoring = MemoryOutputStore(records: stage.records)
    let launcher: any Launching = Launcher(
      configuration: config,
      records: stage.records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
    let handle = try await launcher.launch(prepared.request, as: prepared.row)
    #expect(try await handle.settled().state == .succeeded)
    let spec = try #require(await spawner.specs.last)
    #expect(spec.executable == row.executable)
    #expect(spec.arguments == Self.base(codex: codex) + [
      "-m", "model",
      "-c", "model_reasoning_effort=low",
      "-C", root.url.path,
      "-c", #"mcp_servers.worker.command="/unused""#,
      "-c", #"mcp_servers.x.command="/bin/echo""#,
    ] + (codex ? ["resume", "opaque/雪", "-"] : ["--resume", "opaque/雪"]))
    #expect(spec.stdin == Data(DenialRule.ahead(of: task, talksBack: true).utf8))
  }

  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.a-followup-preserves-codex-and-claude-base-args-and-stdin

  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.fresh-launch-request
  @Test func `fresh launch request`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let next = RecordStage.mint(seed: 2)
    try await stage.records.continueWith("opaque/雪", for: id)
    await stage.settle(id, stage.ending(.succeeded))
    let request = LaunchRequest(
      id: next,
      intent: "new work",
      origin: Origin(session: "new"),
      invocation: InvocationRequest(
        task: "continue",
        workspace: "/explicit",
      ),
    )
    let prepared = try await stage.records.followUp(id, request: request)
    #expect(prepared.row == "c")
    #expect(prepared.request.id == next)
    #expect(prepared.request.invocation.resume == "opaque/雪")
    #expect(prepared.request.origin.session == "new")
    #expect(prepared.request.intent == "new work")
    #expect(await stage.records.read(id)?.continuation == "opaque/雪")
    let live = await stage.started(seed: 3)
    await #expect(throws: ConversationFailure.predecessorRunning) {
      try await stage.records.followUp(live, request: request)
    }
  }

  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.fresh-launch-request

  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.refusals-before-launch
  @Test func `refusals before launch`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let request = LaunchRequest(
      id: RecordStage.mint(seed: 2),
      intent: "new",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "continue"),
    )
    await stage.settle(id, stage.ending(.cancelled))
    await #expect(throws: ConversationFailure.noContinuation) {
      try await stage.records.followUp(id, request: request)
    }
    await #expect(throws: ConversationFailure.unknown) {
      try await stage.records.followUp(RecordStage.mint(seed: 99), request: request)
    }
    await #expect(throws: ConversationFailure.sameDispatch) {
      try await stage.records.followUp(request.id, request: request)
    }
  }
  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.refusals-before-launch
}

private extension ContinuationLaunchesANewDispatchTests {
  static let threadOne = MockSpawner
    .Script(stdout: Data(#"{"thread_id":"thread-one"}"#.utf8 + [10]))

  static func configuration() -> any ConfigurationDescribing {
    var row = CLI(
      executable: "/usr/local/bin/codex",
      args: [],
      taskDelivery: .stdinRaw,
      output: .streamJSONResult,
      verdict: .exitCode,
    )
    // Base args stay first on a follow-up, so resume args name only the verb.
    row.resumeArgs = [
      "resume",
      "{resume}",
    ]
    row.continuationField = "thread_id"
    row.isolation = Isolation(variable: "CODEX_HOME", seed: "")
    return MockScriptedConfiguration.oneRow(row)
  }

  static func base(codex: Bool) -> [String] {
    codex ? [
      "exec",
      "--json",
      "--ignore-user-config",
      "--dangerously-bypass-approvals-and-sandbox",
      "--skip-git-repo-check",
    ] : [
      "-p",
      "--output-format",
      "stream-json",
    ]
  }
}

private extension ContinuationLaunchesANewDispatchTests {
  static func resumeRow(codex: Bool) -> CLI {
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
    row.executable = codex ? "/usr/local/bin/codex" : "/usr/local/bin/claude"
    row.args = base(codex: codex)
    row.resumeArgs = codex ? [
      "resume",
      "{resume}",
      "-",
    ] : [
      "--resume",
      "{resume}",
    ]
    row.taskDelivery = .stdinRaw
    row.continuationField = "session_id"
    row.modelArgs = [
      "-m",
      "{model}",
    ]
    row.effortArgs = [
      "-c",
      "model_reasoning_effort={effort}",
    ]
    row.workspaceArgs = [
      "-C",
      "{workspace}",
    ]
    row.mcpServerArgs = [
      "-c",
      "mcp_servers.{mcp_name}.command={mcp_command}",
    ]
    return row
  }
}
