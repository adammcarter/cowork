import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.resume.resume-uses-follow-up", .timeLimit(.minutes(1)))
struct ResumeUsesFollowUpTests {
  // @use-case:tools.resume.resume-uses-follow-up#unit-tests.daemon-resume-reuses-the-retained-rollout-inode
  @Test func `daemon resume reuses the retained rollout inode`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    let rig = try Self.rig(at: root.url, records: records, output: output)
    let (running, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.acceptor.hand(SocketSession(over: DescriptorChannel(descriptor: pair.mine)))
    _ = try await client.attach(rig.stage.hello(recordsPath: root.url.path))
    let tools = writeTools(daemon: client, session: "s")
    let start = try #require(tools.first { $0.name == "dispatch_start" })
    let first = await start.call(arguments: [
      "backend": "c",
      "workspace": .string(root.url.path),
      "task": "first",
      "intent": "retain rollout",
    ])
    #expect(first.value["isError"] == false, "\(first.value)")
    let firstID = try #require(try await records.list().first?.id)
    // A wait answers with an ending only once its completion is durable; its
    // hour-long bound runs on the stage's dial, which nothing here turns.
    _ = try await client.call(.wait(request: "first", id: firstID.value, milliseconds: 3_600_000))
    let predecessor = try #require(try await records.read(firstID))
    #expect(predecessor.ending?.state == .succeeded)
    #expect(predecessor.continuation == "thread-one")
    let home = try #require(predecessor.launchFacts?.isolatedHome)
    #expect(home.isPresent)
    let resume = try #require(tools.first { $0.name == "dispatch_resume" })
    let answer = await resume.call(arguments: [
      "id": .string(firstID.value),
      "task": "next",
      "intent": "find retained rollout",
    ])
    #expect(answer.value["isError"] == false, "\(answer.value)")
    let nextID = try #require(try await records.list().first { $0.id != firstID }?.id)
    _ = try await client.call(.wait(request: "next", id: nextID.value, milliseconds: 3_600_000))
    let successor = try #require(try await records.read(nextID))
    #expect(successor.launchFacts?.isolatedHome == home)
    #expect(home.isPresent)
    #expect(successor.ending?.state == .succeeded)
    #expect(try await String(decoding: output.read(.stdout, of: nextID).bytes, as: UTF8.self)
      .contains("rollout-found"))
    await client.close()
    pair.theyHangUp()
    await rig.stop(running)
  }

  // @use-case:end tools.resume.resume-uses-follow-up#unit-tests.daemon-resume-reuses-the-retained-rollout-inode

  // @use-case:tools.resume.resume-uses-follow-up#unit-tests.follows
  @Test func follows() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.followedUp(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "owner")
      .first { $0.name == "dispatch_resume" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "task": "Continue",
      "intent": "Finish work",
    ]).value["isError"] == false)
    guard case let .followUp(_, predecessor, launch) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing followUp")
      return
    }
    #expect(predecessor == ToolsRig.record.id)
    #expect(launch.id != predecessor)
    #expect(launch.invocation.task == "Continue")
  }

  // @use-case:end tools.resume.resume-uses-follow-up#unit-tests.follows

  // @use-case:tools.resume.resume-uses-follow-up#unit-tests.running-predecessor-is-not-restarted
  @Test func `running predecessor is not restarted`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_resume" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "task": "Next",
      "intent": "Continue work",
    ])
    #expect(result.value["isError"] == true)
    #expect(result.value["content"][0]["text"].string?.contains("predecessorRunning") == true)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.ending == nil)
    await rig.close()
  }
  // @use-case:end tools.resume.resume-uses-follow-up#unit-tests.running-predecessor-is-not-restarted
}

private extension ResumeUsesFollowUpTests {
  static func configuration(at root: URL) throws -> any ConfigurationDescribing {
    let script = root.appending(path: "codex.sh")
    try Data("""
    #!/bin/sh
    /bin/cat >/dev/null
    if [ "$1" = resume ]; then
      [ "$2" = thread-one ] && [ "$3" = - ] && [ "$#" = 3 ] || exit 41
      [ "$(/bin/cat "$CODEX_HOME/rollout")" = rollout-proof ] || exit 42
      echo rollout-found
    else
      echo rollout-proof > "$CODEX_HOME/rollout"
    fi
    echo '{"thread_id":"thread-one"}'
    """.utf8).write(to: script)
    var row = CLI(
      executable: "/bin/sh",
      args: [script.path],
      taskDelivery: .stdinRaw,
      output: .streamJSONResult,
      verdict: .exitCode,
    )
    row.resumeArgs = [
      "resume",
      "{resume}",
      "-",
    ]
    row.continuationField = "thread_id"
    row.isolation = Isolation(variable: "CODEX_HOME", seed: "")
    return MockScriptedConfiguration.oneRow(row)
  }
}

private extension ResumeUsesFollowUpTests {
  static func rig(
    at root: URL,
    records: any RecordStoring,
    output: any OutputStoring,
  ) throws -> DaemonRig {
    let stage = try DaemonStage(afterwards: .loads(configuration(at: root)))
    return DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: records,
      output: output,
      launchers: LauncherFactory(
        records: records,
        output: output,
        spawner: ProcessSpawner(),
        coworkExecutable: "/unused",
      ),
    )
  }
}
