//: @use-case:conversations.followup.continuation_launches_a_new_dispatch
import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.continuation_launches_a_new_dispatch")
struct ContinuationLaunchesANewDispatchTests {
  @Test(arguments: [false, true])
  func `real followup preserves codex and claude base args and stdin`(_ codex: Bool) async throws {
    let root = try TemporaryRoot()
    let script = root.url.appending(path: "fake-cli.sh")
    try Self.script.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    var row = LaunchStage.minimalRow()
    row.executable = script.path
    row.args = codex ? [
      "exec",
      "--json",
      "--ignore-user-config",
      "--dangerously-bypass-approvals-and-sandbox",
      "--skip-git-repo-check",
    ] : ["-p", "--output-format", "stream-json"]
    row.resumeArgs = codex ? ["resume", "{resume}", "-"] : ["--resume", "{resume}"]
    row.taskDelivery = .stdinRaw
    row.continuationField = "session_id"
    row.modelArgs = ["-m", "{model}"]
    row.effortArgs = ["-c", "model_reasoning_effort={effort}"]
    row.workspaceArgs = ["-C", "{workspace}"]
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
    ))
    let output: any OutputStoring = MemoryOutputStore(records: stage.records)
    let launcher: any Launching = Launcher(
      configuration: ScriptedConfiguration.oneRow(row),
      records: stage.records,
      output: output,
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
    )
    let handle = try await launcher.launch(prepared.request, as: prepared.row)
    #expect(try await handle.settled().state == .succeeded)
    #expect(try await output.read(.stdout, of: prepared.request.id).bytes == Data(task.utf8))
  }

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
}

private extension ContinuationLaunchesANewDispatchTests {
  static let script = #"""
  #!/bin/sh
  if [ "$1" = exec ]; then
    test "$2" = --json || exit 21
    test "$3" = --ignore-user-config || exit 22
    test "$4" = --dangerously-bypass-approvals-and-sandbox || exit 23
    test "$5" = --skip-git-repo-check || exit 24
    test "$6" = resume || exit 25
    test "$7" = 'opaque/雪' || exit 26
    test "$8" = - || exit 27
    shift 8
  else
    test "$1" = -p || exit 31
    test "$2" = --output-format || exit 32
    test "$3" = stream-json || exit 33
    test "$4" = --resume || exit 34
    test "$5" = 'opaque/雪' || exit 35
    shift 5
  fi
  test "$1" = -m && test "$2" = model || exit 41
  test "$3" = -c && test "$4" = model_reasoning_effort=low || exit 42
  test "$5" = -C && test -d "$6" || exit 43
  /bin/cat
  """#
}

//: @use-case:end conversations.followup.continuation_launches_a_new_dispatch
