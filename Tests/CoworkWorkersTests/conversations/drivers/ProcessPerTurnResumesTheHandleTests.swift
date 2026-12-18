import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.drivers.process-per-turn-resumes-the-handle")
struct ProcessPerTurnResumesTheHandleTests {
  // @use-case:conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.relaunch-keeps-answer-delimiter
  @Test(arguments: [
    false,
    true,
  ], [
    OutputMode.raw,
    .streamJSONResult,
  ])
  func `relaunch keeps answer delimiter`(_ codex: Bool, _ mode: OutputMode) async throws {
    let root = try TemporaryRoot()
    for turn in 1 ... 2 {
      try Data().write(to: root.url.appending(path: "release-\(turn)"))
    }
    var row = ResumeTurnShell.row(root: root.url.path(), codex: codex)
    row.output = mode
    let rig = SessionDriverRig(row: row, spawner: ProcessSpawner())
    let handle = try await rig.launch()
    let input = try #require(handle as? any ConversationInput)
    let service = conversations(records: rig.records)
    await service.attach(input, to: rig.id)
    #expect(await eventually { await rig.records.read(rig.id)?.conversation?.phase == .awaiting })
    // Every output rule keeps the same transcript — the worker's own bytes.
    // The rule decides what the answer is, and a relaunched process appends to
    // the transcript the turn before it left behind.
    let first = await rig.output.read(.stdout, of: rig.id).bytes
    #expect(String(decoding: first, as: UTF8.self).contains("READY"))
    _ = try await service.perform(.reply(expected: 1, text: "next"), for: rig.id)
    #expect(await eventually { await rig.records.read(rig.id)?.conversation?.phase == .awaiting })
    let expected = first + Data(String(decoding: first, as: UTF8.self)
      .replacingOccurrences(of: "READY", with: "APPLE").utf8)
    #expect(await rig.output.read(.stdout, of: rig.id).bytes == expected)
    _ = try await service.perform(.finish(expected: 2), for: rig.id)
    #expect(try await handle.settled().state == .succeeded)
    await service.detach(rig.id)
  }

  // @use-case:end conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.relaunch-keeps-answer-delimiter

  // @use-case:conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.resumes-after-exit
  @Test(arguments: [
    false,
    true,
  ])
  func `resumes after exit`(_ followUp: Bool) async throws {
    let stage = Self.resumingStage()
    let handle = try await stage.launch(LaunchRequest(
      id: stage.id,
      intent: "session ordering",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first", model: "chosen", resume: followUp ? "old" : nil),
      toolServers: [ToolServerRequest(name: "x")],
      conversation: .streamJSON,
    ))
    let awaited = await eventually {
      await stage.records.read(stage.id)?.conversation?.phase == .awaiting
    }
    #expect(awaited)
    if awaited {
      #expect(await stage.records.read(stage.id)?.ending == nil)
      _ = try await stage.records.converse(stage.id, .reply(expected: 1, text: "雪\nnext"))
      try await (handle as? any ConversationInput)?.send(ConversationFrame(
        turn: 2,
        message: "雪\nnext",
      ))
      #expect(await eventually { await stage.spawner.specs.count == 2 })
      #expect(await stage.spawner.specs.last?.arguments == [
        "first",
        "雪\nnext",
        "-m",
        "chosen",
        "-c",
        "mcp_servers.worker.command=\"/opt/cowork\"",
        "-c",
        "mcp_servers.x.command=\"/bin/echo\"",
        "again",
        "handle-1",
        "雪\nnext",
      ])
      await (handle as? any ConversationInput)?.closeInput()
    } else {
      await handle.cancel()
    }
  }

  // @use-case:end conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.resumes-after-exit

  // @use-case:conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.terminal-turn-cannot-remain-awaiting
  @Test(arguments: [
    false,
    true,
  ])
  func `terminal turn cannot remain awaiting`(_ failed: Bool) async throws {
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [],
      resumeArgs: [
        "{resume}",
        "{task}",
      ],
      driver: "resume-per-turn",
    )
    let spawner = MockSpawner(fallback: .init(
      stdout: failed ? Data("{\"session_id\":\"handle\"}\n".utf8) : Data(),
      ending: .exited(failed ? 1 : 0),
    ))
    let rig = SessionDriverRig(row: row, spawner: spawner)
    let handle = try await rig.launch()
    let ending = try await handle.settled()
    #expect(ending.state == .failed)
    if !failed {
      #expect(ending.reason == "session.continuation_absent")
    }
    #expect(await spawner.specs.count == 1)
  }

  // @use-case:end conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.terminal-turn-cannot-remain-awaiting

  // @use-case:conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.many-sessions
  @Test(.soak) func `many sessions`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 40 {
        group.addTask { try await `resumes after exit`(true) }
      }
      try await group.waitForAll()
    }
  }

  // @use-case:end conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.many-sessions

  // @use-case:conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.real-processes-resume-through-conversation-service
  @Test func `real processes resume through conversation service`() async throws {
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [
        "-c",
        #"if [ "$#" -gt 0 ]; then test "$1" = resume-proof && "#
          + #"test "$2" = '雪 reply' || exit 1; fi; "#
          + #"printf '%s\n' '{"session_id":"resume-proof"}'"#,
        "driver",
      ],
      resumeArgs: [
        "{resume}",
        "{task}",
      ],
      driver: "resume-per-turn",
    )
    let rig = SessionDriverRig(row: row, spawner: ProcessSpawner())
    let handle = try await rig.launch()
    let service = conversations(records: rig.records)
    let input = try #require(handle as? any ConversationInput)
    await service.attach(input, to: rig.id)
    #expect(await eventually { await rig.records.read(rig.id)?.conversation?.phase == .awaiting })
    _ = try await service.perform(.reply(expected: 1, text: "雪 reply"), for: rig.id)
    #expect(await eventually { await rig.records.read(rig.id)?.conversation?.phase == .awaiting })
    #expect(await rig.records.read(rig.id)?.conversation?.turn == 2)
    _ = try await service.perform(.finish(expected: 2), for: rig.id)
    #expect(try await handle.settled().state == .succeeded)
    #expect(await rig.records.read(rig.id)?.completion != nil)
    await service.detach(rig.id)
  }

  // @use-case:end conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.real-processes-resume-through-conversation-service

  // @use-case:conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.persistence-failure-cannot-leave-an-awaiting-session
  @Test(arguments: [
    false,
    true,
  ])
  func `persistence failure cannot leave an awaiting session`(_ turn: Bool) async throws {
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [],
      resumeArgs: ["{resume}"],
      driver: "resume-per-turn",
    )
    row.modelArgs = [
      "-m",
      "{model}",
    ]
    let memory = MemoryRecordStore()
    let records = MockConversationFaultRecords(memory, turn: turn)
    let output = MemoryOutputStore(records: memory)
    let watching = MockSettlementProbe()
    let spawner = MockSpawner(fallback: .init(stdout: Data("{\"session_id\":\"handle\"}\n".utf8)))
    let launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      files: MemoryLaunchFiles(),
      watching: watching,
    )
    let stage = LaunchStage()
    let handle = try await launcher.launch(interactive(stage), as: "c")
    #expect(await eventually { await !watching.faults.isEmpty })
    #expect(await watching.endings.isEmpty)
    #expect(await memory.read(stage.id)?.completion == nil)
    await handle.cancel()
  }
  // @use-case:end conversations.drivers.process-per-turn-resumes-the-handle#unit-tests.persistence-failure-cannot-leave-an-awaiting-session
}

private extension ProcessPerTurnResumesTheHandleTests {
  func interactive(_ stage: LaunchStage) -> LaunchRequest {
    LaunchRequest(
      id: stage.id,
      intent: "drivers",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first", model: "chosen"),
      conversation: .streamJSON,
    )
  }
}

private extension ProcessPerTurnResumesTheHandleTests {
  static func resumingStage() -> LaunchStage {
    var row = LaunchStage.minimalRow()
    row.mcpServerArgs = [
      "-c",
      "mcp_servers.{mcp_name}.command={mcp_command}",
    ]
    row.modelArgs = [
      "-m",
      "{model}",
    ]
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [
        "first",
        "{task}",
      ],
      resumeArgs: [
        "again",
        "{resume}",
        "{task}",
      ],
      driver: "resume-per-turn",
    )
    return LaunchStage(
      row: row,
      script: .init(stdout: Data("{\"session_id\":\"handle-1\"}\n".utf8)),
      servers: ["x": ToolServer(command: "/bin/echo")],
    )
  }
}
