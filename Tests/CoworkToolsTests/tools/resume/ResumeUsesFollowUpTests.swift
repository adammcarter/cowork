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

@Suite("tools.resume.resume-uses-follow-up", .timeLimit(.minutes(1)))
struct ResumeUsesFollowUpTests {
  // @use-case:tools.resume.resume-uses-follow-up#unit-tests.daemon-resume-reuses-the-retained-rollout-inode
  @Test func `daemon resume reuses the retained rollout inode`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    let spawner = MockSpawner(scripts: [Self.threadOne, Self.threadOne])
    let rig = try Self.rig(at: root.url, records: records, output: output, spawner: spawner)
    let (running, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    let served = DescriptorChannel(descriptor: pair.mine)
    await rig.acceptor.hand(SocketSession(over: served, clock: ManualClock()))
    _ = try await client.attach(rig.stage.hello(recordsPath: root.url.path))
    let tools = writeTools(daemon: client, session: "s")
    let start = try #require(tools.first { $0.name == "dispatch_start" })
    let first = await start.call(arguments: [
      "backend": "c",
      "workspace": .string(root.url.path),
      "task": "first",
      "intent": "retain rollout",
    ])
    #expect(first.value["isError"] == false, "\(first.value["content"])")
    let firstID = try #require(try await records.list().first?.id)
    // A predecessor is read back once its completion is durable.
    try await Self.ended(firstID, through: client)
    let predecessor = try #require(try await records.read(firstID))
    #expect(predecessor.ending?.state == .succeeded)
    #expect(predecessor.continuation == "thread-one")
    let home = try #require(predecessor.launchFacts?.isolatedHome)
    #expect(home.isPresent)
    // What the first worker left in its home, for the next to find.
    let rollout = URL(filePath: home.path).appending(path: "rollout")
    try Data("rollout-proof".utf8).write(to: rollout)
    let resume = try #require(tools.first { $0.name == "dispatch_resume" })
    let answer = await resume.call(arguments: [
      "id": .string(firstID.value),
      "task": "next",
      "intent": "find retained rollout",
    ])
    #expect(answer.value["isError"] == false, "\(answer.value)")
    let nextID = try #require(try await records.list().first { $0.id != firstID }?.id)
    try await Self.ended(nextID, through: client)
    let successor = try #require(try await records.read(nextID))
    #expect(successor.launchFacts?.isolatedHome == home)
    #expect(home.isPresent)
    #expect(successor.ending?.state == .succeeded)
    let resumed = try #require(await spawner.specs.last)
    #expect(Array(resumed.arguments.suffix(3)) == ["resume", "thread-one", "-"])
    #expect(resumed.environment["CODEX_HOME"] == home.path)
    #expect(try String(contentsOf: rollout, encoding: .utf8) == "rollout-proof")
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
    #expect(result.value["content"][0]["text"].string?
      .contains("conversation.predecessor_running") == true)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.ending == nil)
    await rig.close()
  }
  // @use-case:end tools.resume.resume-uses-follow-up#unit-tests.running-predecessor-is-not-restarted
}

private extension ResumeUsesFollowUpTests {
  /// A codex-like row: its resume arguments name the thread, and every
  /// dispatch on it runs with an isolated CODEX_HOME.
  static func configuration() -> any ConfigurationDescribing {
    var row = CLI(
      executable: "/usr/local/bin/codex",
      args: [],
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
  /// Each scripted run answers the thread it is on, as codex does.
  static let threadOne = MockSpawner
    .Script(stdout: Data(#"{"thread_id":"thread-one"}"#.utf8 + [10]))

  /// Returns once `id`'s completion is durable, read through dispatch status.
  static func ended(
    _ id: DispatchID,
    through client: some DaemonCalling,
  ) async throws {
    while true {
      let answer = try await client.call(.status(request: "settled", id: id.value))
      if case let .status(record) = answer, record.completion != nil {
        return
      }
      await Task.yield()
    }
  }

  static func rig(
    at root: URL,
    records: any RecordStoring,
    output: any OutputStoring,
    spawner: MockSpawner,
  ) throws -> DaemonRig {
    let stage = try DaemonStage(afterwards: .loads(configuration()))
    return DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: records,
      output: output,
      launchers: LauncherFactory(
        records: records,
        output: output,
        spawner: spawner,
        coworkExecutable: "/unused",
        clock: ManualClock(),
      ),
    )
  }
}
