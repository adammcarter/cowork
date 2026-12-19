import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker that is refused a permission and quietly works around it hands the
/// caller work nobody sanctioned. Cowork says so itself, on every dispatch, in
/// front of whatever the caller had to say.
@Suite("workers.launch.the-denial-rule-precedes-every-workers-prose")
struct TheDenialRulePrecedesEveryWorkersProseTests {
  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.the-carrier-opens-with-the-rule-and-then-the-callers-prose
  @Test func `the carrier opens with the rule and then the callers prose`() async throws {
    let stage = LaunchStage(row: Self.carrierRow(), script: .init(lingers: .seconds(5)))
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    let handle = try await stage.launch(stage.request(standingText: "# Standing\nBe brief."))
    #expect(stage.files.written(for: stage.id)[carrier] == """
    If a permission or approval is denied, report it in your final answer and stop; \
    never work around it.

    # Standing
    Be brief.
    """)
    await handle.cancel()
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.the-carrier-opens-with-the-rule-and-then-the-callers-prose

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-row-with-standing-args-gets-a-carrier-even-with-no-caller-prose
  @Test func `a row with standing args gets a carrier even with no caller prose`() async throws {
    let stage = LaunchStage(row: Self.carrierRow())
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    _ = try await stage.launch().settled()
    #expect(stage.files.written(for: stage.id)[carrier] == DenialRule.text)
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments.contains(carrier))
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-row-with-standing-args-gets-a-carrier-even-with-no-caller-prose

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-row-with-no-standing-args-has-the-rule-prepended-to-its-task
  @Test func `a row with no standing args has the rule prepended to its task`() async throws {
    let stage = LaunchStage(row: LaunchStage.minimalRow())
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments == ["-p", DenialRule.text + "\n\nDo the thing"])
    #expect(stage.files.written(for: stage.id).isEmpty)
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-row-with-no-standing-args-has-the-rule-prepended-to-its-task

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.the-record-keeps-the-callers-brief-not-the-copy-the-worker-was-handed
  @Test func `the record keeps the callers brief, not the copy the worker was handed`(
  ) async throws {
    let stage = LaunchStage(row: LaunchStage.minimalRow())
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()
    let record = await stage.records.read(stage.id)
    #expect(record?.task == "Do the thing")
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.the-record-keeps-the-callers-brief-not-the-copy-the-worker-was-handed

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-stdin-row-gets-the-rule-in-front-of-the-task-it-is-fed
  @Test func `a stdin row gets the rule in front of the task it is fed`() async throws {
    var row = LaunchStage.minimalRow()
    row.args = []
    row.taskDelivery = .stdinRaw
    let stage = LaunchStage(row: row)
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.stdin == Data((DenialRule.text + "\n\nDo the thing").utf8))
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-stdin-row-gets-the-rule-in-front-of-the-task-it-is-fed

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.the-record-says-which-route-the-rule-took
  @Test(arguments: [
    (true, StandingRule.carrier),
    (false, StandingRule.task),
  ])
  func `the record says which route the rule took`(
    _ carries: Bool, _ expected: StandingRule,
  ) async throws {
    let stage = LaunchStage(row: carries ? Self.carrierRow() : LaunchStage.minimalRow())
    _ = try await stage.launch().settled()
    let record = await stage.records.read(stage.id)
    #expect(record?.launchFacts?.standingRule == expected.rawValue)
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.the-record-says-which-route-the-rule-took

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.an-acp-sessions-first-prompt-carries-the-rule-and-no-later-one-does
  @Test func `an acp session's first prompt carries the rule, and no later one does`(
  ) async throws {
    let workspace = try TemporaryRoot()
    let spawner = MockProgramSpawner(fallback: Self.acpWorker())
    let rig = SessionDriverRig(row: Self.acpRow(), spawner: spawner)

    let prompts = try await Self.converse(
      on: rig,
      spawner: spawner,
      workspace: workspace.url.path,
    )

    #expect(prompts == [DenialRule.text + "\n\nfirst 雪\nline", "雪\nnext"])
    let record = await rig.records.read(rig.id)
    #expect(record?.task == "first 雪\nline")
    #expect(record?.launchFacts?.standingRule == StandingRule.task.rawValue)
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.an-acp-sessions-first-prompt-carries-the-rule-and-no-later-one-does

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.an-acp-session-with-a-carrier-is-prompted-with-the-brief-alone
  @Test func `an acp session with a carrier is prompted with the brief alone`() async throws {
    let workspace = try TemporaryRoot()
    let spawner = MockProgramSpawner(fallback: Self.acpWorker())
    var row = Self.acpRow()
    row.standingFile = "{workspace}/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let rig = SessionDriverRig(row: row, spawner: spawner)

    let prompts = try await Self.converse(
      on: rig,
      spawner: spawner,
      workspace: workspace.url.path,
    )

    #expect(prompts == ["first 雪\nline", "雪\nnext"])
    let record = await rig.records.read(rig.id)
    #expect(record?.launchFacts?.standingRule == StandingRule.carrier.rawValue)
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.an-acp-session-with-a-carrier-is-prompted-with-the-brief-alone

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-worker-handed-the-talk-back-server-is-told-to-report-with-tell-parent
  @Test(arguments: [
    true,
    false,
  ])
  func `a worker handed the talk-back server is told to report with tell_parent`(
    _ carries: Bool,
  ) async throws {
    let row = Self.talkBackRow(carries ? Self.carrierRow() : LaunchStage.minimalRow())
      .declaring(ToolServerRevision.served)
    let stage = LaunchStage(row: row)
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()

    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments.contains("mcp__worker"))
    if carries {
      #expect(stage.files.written(for: stage.id)[carrier] == DenialRule.talkBackText)
    } else {
      #expect(spec.arguments.contains(DenialRule.talkBackText + "\n\nDo the thing"))
    }
  }

  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-worker-handed-the-talk-back-server-is-told-to-report-with-tell-parent

  // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-worker-not-handed-it-is-never-told-of-the-talk-back-tools
  @Test(arguments: [
    (true, "2025-06-18"),
    (false, "2025-06-18"),
    (true, nil),
    (false, nil),
  ] as [(Bool, String?)])
  func `a worker not handed the talk-back server is never told of its tools`(
    _ carries: Bool,
    _ revision: String?,
  ) async throws {
    let row = Self.talkBackRow(carries ? Self.carrierRow() : LaunchStage.minimalRow())
      .declaring(revision)
    let stage = LaunchStage(row: row)
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()

    let spec = try #require(await stage.spawner.specs.first)
    #expect(!spec.arguments.contains("mcp__worker"))
    let rule = try #require(carries
      ? stage.files.written(for: stage.id)[carrier]
      : spec.arguments.first { $0.hasSuffix("Do the thing") })
    #expect(rule.hasPrefix(
      "If a permission or approval is denied, report it in your final answer and stop; "
        + "never work around it.",
    ))
    for tool in ["tell_parent", "ask_parent", "finish"] {
      #expect(!rule.contains(tool))
    }
  }
  // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#unit-tests.a-worker-not-handed-it-is-never-told-of-the-talk-back-tools
}

// MARK: - Helpers

private extension TheDenialRulePrecedesEveryWorkersProseTests {
  static func carrierRow() -> CLI {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    return row
  }

  /// The row, able to carry servers by flag.
  static func talkBackRow(_ row: CLI) -> CLI {
    var row = row
    row.mcpServerArgs = ["--allowed-tools", "mcp__{mcp_name}"]
    return row
  }

  static func acpRow() -> CLI {
    var row = LaunchStage.minimalRow()
    row.args = []
    row.output = .streamJSONResult
    row.session = Session(
      protocolName: .acp,
      args: [],
      driver: "acp",
      turnSeconds: 5,
    )
    return row
  }

  /// Launches the session, answers its first turn with one reply, finishes,
  /// and returns the text of every session/prompt the worker was sent.
  static func converse(
    on rig: SessionDriverRig,
    spawner: MockProgramSpawner,
    workspace: String,
  ) async throws -> [String] {
    let handle = try await rig.launch(task: "first 雪\nline", workspace: workspace)
    let input = try #require(handle as? any ConversationInput)
    try #require(await awaits(turn: 1, on: rig))

    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "雪\nnext"))
    try await input.send(ConversationFrame(turn: 2, message: "雪\nnext"))
    try #require(await awaits(turn: 2, on: rig))
    _ = try await rig.records.converse(rig.id, .finish(expected: 2))
    await input.closeInput()
    #expect(try await handle.settled().state == .succeeded)

    let worker = try #require(await spawner.handles.first)
    return try await worker.written
      .split(separator: 10)
      .compactMap { line in
        try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
      }
      .filter { $0["method"] as? String == "session/prompt" }
      .compactMap { request in
        let params = request["params"] as? [String: Any]
        return (params?["prompt"] as? [[String: Any]])?.first?["text"] as? String
      }
  }

  static func awaits(turn: Int, on rig: SessionDriverRig) async -> Bool {
    await rig.records.until { records in
      let journal = records.read(rig.id)?.conversation
      return journal?.phase == .awaiting && journal?.turn == turn
    }
  }

  /// An ACP agent that negotiates, then ends each prompt's turn at once.
  static func acpWorker() -> MockProgramHandle.Program {
    { process in
      guard await process.readLine() != nil else { return .exited(10) }
      await process.say(line(#"{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":1}}"#))
      guard await process.readLine() != nil else { return .exited(11) }
      await process.say(line(#"{"jsonrpc":"2.0","id":1,"result":{"sessionId":"s"}}"#))
      var prompt = 1
      while await process.readLine() != nil {
        prompt += 1
        await process
          .say(line(#"{"jsonrpc":"2.0","id":\#(prompt),"result":{"stopReason":"end_turn"}}"#))
      }
      return .exited(0)
    }
  }

  static func line(_ text: String) -> Data {
    Data((text + "\n").utf8)
  }
}
