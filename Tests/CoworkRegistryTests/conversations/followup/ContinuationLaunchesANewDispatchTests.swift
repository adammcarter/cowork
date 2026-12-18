import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.continuation-launches-a-new-dispatch")
struct ContinuationLaunchesANewDispatchTests {
  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.real-isolated-process-resumes-its-rollout
  @Test(arguments: [
    false,
    true,
  ])
  func `real isolated process resumes its rollout`(_ retain: Bool) async throws {
    let root = try TemporaryRoot()
    let configuration = try configuration(at: root.url)
    let records = FileRecordStore(root: root.url)
    let launcher = Launcher(
      configuration: configuration,
      records: records,
      output: FileOutputStore(root: root.url),
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
    )
    let first = LaunchStage().request()
    let handle = try await launcher.launch(first, as: "c")
    #expect(try await handle.settled().state == .succeeded)
    #expect(try await records.read(first.id)?.continuation == "thread-one")
    let home = try #require(try await records.read(first.id)?.launchFacts?.isolatedHome)
    #expect(home.isPresent)
    // Recovery cleanup after owner loss must honor the durable continuation too.
    _ = try await LaunchFileWriter(records: records).removeAll(for: first.id)
    #expect(home.isPresent)
    let next = LaunchRequest(
      id: WaitStage.mint(seed: 2),
      intent: "resume",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: retain ? "retain" : "next"),
    )
    let follow = try await records.followUp(first.id, request: next, configuration: configuration)
    let resumed = try await launcher.launch(follow.request, as: follow.row)
    #expect(follow.request.inheritedIsolatedHome == home)
    #expect(try await resumed.settled().state == .succeeded)
    #expect(try await records.read(next.id)?.launchFacts?.isolatedHome == home)
    #expect(home.isPresent == retain)
  }

  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.real-isolated-process-resumes-its-rollout

  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.real-followup-preserves-codex-and-claude-base-args-and-stdin
  @Test(arguments: [
    false,
    true,
  ])
  func `real followup preserves codex and claude base args and stdin`(_ codex: Bool) async throws {
    let root = try TemporaryRoot()
    let script = root.url.appending(path: "fake-cli.sh")
    try Self.script.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    let row = Self.resumeRow(script: script, codex: codex)
    let stage = WaitStage()
    let predecessor = await stage.started()
    try await stage.records.continueWith("opaque/雪", for: predecessor)
    await stage.settle(predecessor, stage.ending(.succeeded))
    let task = "continue 雪\n$(do not execute)"
    let prepared = try await stage.records.followUp(predecessor, request: LaunchRequest(
      id: WaitStage.mint(seed: 2),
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
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
    )
    let handle = try await launcher.launch(prepared.request, as: prepared.row)
    #expect(try await handle.settled().state == .succeeded)
    #expect(try await output.read(.stdout, of: prepared.request.id).bytes
      == Data(DenialRule.ahead(of: task).utf8))
  }

  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.real-followup-preserves-codex-and-claude-base-args-and-stdin

  // @use-case:conversations.followup.continuation-launches-a-new-dispatch#unit-tests.fresh-launch-request
  @Test func `fresh launch request`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let next = WaitStage.mint(seed: 2)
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
    let stage = WaitStage()
    let id = await stage.started()
    let request = LaunchRequest(
      id: WaitStage.mint(seed: 2),
      intent: "new",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "continue"),
    )
    await stage.settle(id, stage.ending(.cancelled))
    await #expect(throws: ConversationFailure.noContinuation) {
      try await stage.records.followUp(id, request: request)
    }
    await #expect(throws: ConversationFailure.unknown) {
      try await stage.records.followUp(WaitStage.mint(seed: 99), request: request)
    }
    await #expect(throws: ConversationFailure.sameDispatch) {
      try await stage.records.followUp(request.id, request: request)
    }
  }
  // @use-case:end conversations.followup.continuation-launches-a-new-dispatch#unit-tests.refusals-before-launch
}

private extension ContinuationLaunchesANewDispatchTests {
  func configuration(at root: URL) throws -> any ConfigurationDescribing {
    let script = root.appending(path: "codex")
    try Data("""
    #!/bin/sh
    task=$(/bin/cat)
    if [ "$1" = resume ]; then
      [ -f "$CODEX_HOME/rollout" ] || { echo 'no rollout found' >&2; exit 42; }
      case "$task" in *retain) echo '{"thread_id":"thread-one"}';; esac
    else
      echo rollout > "$CODEX_HOME/rollout"
      echo '{"thread_id":"thread-one"}'
    fi
    """.utf8).write(to: script)
    var row = CLI(
      executable: "/bin/sh",
      args: [script.path],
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
}

private extension ContinuationLaunchesANewDispatchTests {
  static let script = #"""
  #!/bin/sh
  if [ "$1" = exec ]; then
    test "$2" = --json || exit 21
    test "$3" = --ignore-user-config || exit 22
    test "$4" = --dangerously-bypass-approvals-and-sandbox || exit 23
    test "$5" = --skip-git-repo-check || exit 24
    resume=resume
    shift 5
  else
    test "$1" = -p || exit 31
    test "$2" = --output-format || exit 32
    test "$3" = stream-json || exit 33
    resume=--resume
    shift 3
  fi
  test "$1" = -m && test "$2" = model || exit 41
  test "$3" = -c && test "$4" = model_reasoning_effort=low || exit 42
  test "$5" = -C && test -d "$6" || exit 43
  shift 6
  test "$1" = -c && test "$2" = 'mcp_servers.worker.command="/unused"' || exit 48
  test "$3" = -c && test "$4" = 'mcp_servers.x.command="/bin/echo"' || exit 49
  shift 4
  test "$1" = "$resume" || exit 44
  test "$2" = 'opaque/雪' || exit 45
  if [ "$resume" = resume ]; then
    test "$3" = - && test "$#" = 3 || exit 46
  else
    test "$#" = 2 || exit 47
  fi
  /bin/cat
  """#
}

private extension ContinuationLaunchesANewDispatchTests {
  static func resumeRow(script: URL, codex: Bool) -> CLI {
    var row = LaunchStage.minimalRow()
    row.executable = script.path
    row.args = codex ? [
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
