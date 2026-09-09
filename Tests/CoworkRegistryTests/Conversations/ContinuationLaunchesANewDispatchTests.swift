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
  func configuration(at root: URL) throws -> any ConfigurationDescribing {
    let script = root.appending(path: "codex")
    try Data("""
    #!/bin/sh
    task=$(/bin/cat)
    if [ "$1" = resume ]; then
      [ -f "$CODEX_HOME/rollout" ] || { echo 'no rollout found' >&2; exit 42; }
      if [ "$task" = retain ]; then echo '{"thread_id":"thread-one"}'; fi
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
    row.resumeArgs = [
      script.path,
      "resume",
      "{resume}",
    ]
    row.continuationField = "thread_id"
    row.isolation = Isolation(variable: "CODEX_HOME", seed: "")
    return ScriptedConfiguration.oneRow(row)
  }
}

//: @use-case:end conversations.followup.continuation_launches_a_new_dispatch
