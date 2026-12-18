import CoworkConfig
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a-follow-up-uses-resume-args-in-place-of-args")
struct AFollowUpUsesResumeArgsInPlaceOfArgsTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  // @use-case:workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.configured-shapes-execute-exact-fresh-and-followup-argv
  @Test(arguments: [
    "claude",
    "codex",
    "cursor",
    "grok",
    "opencode",
  ])
  func `configured shapes execute exact fresh and followup argv`(_ name: String) async throws {
    let stage = try FullConfigurationLaunchStage(name: name)
    #expect(stage.row.session == nil, "No session is declared by this configured row")
    let transcript = try #require(Bundle.module.url(
      forResource: name, withExtension: "jsonl", subdirectory: "Fixtures/Streams",
    ))
    for turn in 1 ... 2 {
      let id = WaitStage.mint(seed: UInt64(turn))
      #expect(try await stage.run(turn: turn, transcript: transcript).state == .succeeded)
      let actual = try Data(contentsOf: stage.capture("argv", turn: turn)).split(separator: 0)
        .map { String(decoding: $0, as: UTF8.self) }
      #expect(actual == Self.configuredArguments(
        stage,
        turn: turn,
        resume: turn == 2 ? name + "-thread" : nil,
      ))
      try Self.checkInput(stage, turn: turn)
      try Self.checkCarrier(stage, turn: turn)
      #expect(try await stage.records.read(id)?.launchFacts?.provisionedWorkspace?.path == stage
        .workspace)
      _ = try await LaunchFileWriter(records: stage.records).removeAll(for: id)
      #expect(FileManager.default.fileExists(atPath: stage.workspace))
    }
  }

  // @use-case:end workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.configured-shapes-execute-exact-fresh-and-followup-argv

  // @use-case:workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.configured-full-choice-support-is-explicit
  @Test(arguments: [
    "claude",
    "codex",
    "cursor",
    "grok",
    "opencode",
  ])
  func `configured full choice support is explicit`(_ name: String) throws {
    let row = try #require(FullConfiguration.load().clis[name])
    let request = InvocationRequest(
      task: "task",
      model: "chosen",
      effort: "low",
      workspace: "/workspace",
      hasStandingText: true,
      standingDirectory: "/records/standing/d",
    )
    if name == "claude" {
      #expect(try builder.build(row, for: request).standingFile != nil)
    } else {
      #expect(throws: InvocationRefusal.rowTakesNoStanding) { try builder.build(row, for: request) }
    }
    if name == "cursor" {
      #expect(throws: InvocationRefusal.rowTakesNoEffort) {
        try builder.build(row, for: request.updating { $0.hasStandingText = false })
      }
    }
    if name == "opencode" {
      #expect(!row.supportsToolServers)
    }
  }

  // @use-case:end workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.configured-full-choice-support-is-explicit

  // @use-case:workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.resume-uses-the-same-effective-base-as-a-fresh-session
  @Test(arguments: [
    "resume-per-turn",
    "retained",
  ], [
    false,
    true,
  ])
  func `resume uses the same effective base as a fresh session`(
    driver: String,
    empty: Bool,
  ) throws {
    let row = Self.sessionRow()
    let session = Session(
      protocolName: .streamJSON,
      args: empty ? [] : [
        "session",
        "--json",
      ],
      resumeArgs: [
        "--session-resume",
        "{resume}",
      ],
      driver: driver,
    )
    let builder = InvocationBuilder()
    let request = InvocationRequest(
      task: "雪\nnext",
      model: "model",
      effort: "low",
      workspace: "/work space",
      resume: "opaque/雪",
      hasStandingText: true,
      standingDirectory: "/records/standing/d",
    )
    let invocation = try builder.build(row, for: request, session: session)
    let base = empty ? (driver == "resume-per-turn" ? row.args : []) : session.args
    #expect(invocation.arguments + invocation.continuationArguments == base + [
      "-m",
      "model",
      "-c",
      "model_reasoning_effort=low",
      "-C",
      "/work space",
      "--standing",
      "/records/standing/d/standing.md",
      "--session-resume",
      "opaque/雪",
    ])
    #expect(invocation.continuationArguments == [
      "--session-resume",
      "opaque/雪",
    ])
    #expect(invocation.stdinTask == request.task)
  }

  // @use-case:end workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.resume-uses-the-same-effective-base-as-a-fresh-session

  // @use-case:workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.a-follow-up-carries-resume-args-last-after-normal-options
  @Test func `a follow-up carries resume_args last after normal options`(
  ) throws {
    var row = Self.row()
    row.resumeArgs = [
      "--resume",
      "{resume}",
    ]
    row.continuationField = "session_id"
    row.modelArgs = [
      "-m",
      "{model}",
    ]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "more", model: "opus", resume: "s_9"),
    )
    #expect(line.continuationArguments == [
      "--resume",
      "s_9",
    ])
    #expect(
      line.arguments + line.continuationArguments == [
        "-p",
        "more",
        "-m",
        "opus",
        "--resume",
        "s_9",
      ],
      "argv delivery still fills the base task slot",
    )
  }
  // @use-case:end workers.invocation.a-follow-up-uses-resume-args-in-place-of-args#unit-tests.a-follow-up-carries-resume-args-last-after-normal-options
}

// MARK: - Helpers

private extension AFollowUpUsesResumeArgsInPlaceOfArgsTests {
  static let request = InvocationRequest(task: "t")

  static func row() -> CLI {
    CLI(
      executable: "/bin/c",
      args: [
        "-p",
        "{task}",
      ],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
  }
}

private extension AFollowUpUsesResumeArgsInPlaceOfArgsTests {
  static func sessionRow() -> CLI {
    var row = Self.row()
    row.args = [
      "exec",
      "--json",
    ]
    row.taskDelivery = .stdinRaw
    row.resumeArgs = [
      "resume",
      "{resume}",
      "-",
    ]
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
    row.standingFile = "{workspace}/standing.md"
    row.standingArgs = [
      "--standing",
      "{standing_file}",
    ]
    return row
  }
}

private extension AFollowUpUsesResumeArgsInPlaceOfArgsTests {
  /// What the row is actually handed: a row that cannot carry standing text has
  /// cowork's denial rule in front of the caller's brief.
  static func handed(_ stage: FullConfigurationLaunchStage) -> String {
    stage.row.standingArgs == nil ? DenialRule.ahead(of: stage.task) : stage.task
  }

  static func checkInput(_ stage: FullConfigurationLaunchStage, turn: Int) throws {
    let input = try Data(contentsOf: stage.capture("stdin", turn: turn))
    if stage.name == "claude" {
      let object = try #require(JSONSerialization.jsonObject(with: input) as? [String: Any])
      let message = try #require(object["message"] as? [String: Any])
      #expect(message["content"] as? String == handed(stage))
    } else {
      #expect(input == (stage.name == "codex" ? Data(handed(stage).utf8) : Data()))
    }
  }

  static func checkCarrier(_ stage: FullConfigurationLaunchStage, turn: Int) throws {
    guard let carrier = stage.carrier(turn: turn) else { return }
    let materialized = try String(contentsOf: stage.capture("carrier", turn: turn), encoding: .utf8)
    if stage.name == "grok" {
      let document = try TOMLDocumentReader().read(materialized)
      #expect(document["mcp_servers"]?.table?["x"]?.table?["command"] == .string("/bin/echo"))
    } else {
      let document = try #require(JSONSerialization
        .jsonObject(with: Data(materialized.utf8)) as? [String: Any])
      let servers = try #require(document["mcpServers"] as? [String: [String: Any]])
      #expect(servers["x"]?["command"] as? String == "/bin/echo")
      #expect(servers["x"]?["args"] as? [String] == ["hello"])
    }
    #expect(!FileManager.default.fileExists(atPath: carrier))
  }

  static func configuredArguments(
    _ stage: FullConfigurationLaunchStage, turn: Int, resume: String?,
  ) -> [String] {
    let name = stage.name
    let task = handed(stage)
    let workspace = stage.workspace
    let base: [String]
    let tail: [String]
    switch name {
    case "claude":
      base = claudeArguments(
        standing: stage.standingCarrier(turn: turn) ?? "",
        config: stage.files.toolServerConfigPath(for: WaitStage.mint(seed: UInt64(turn))),
      )
      tail = resume.map { ["--resume", $0] } ?? []
    case "codex":
      base = codexArguments(workspace: workspace)
      tail = resume.map { ["resume", $0] } ?? []
    case "cursor":
      base = [
        "-p",
        task,
        "--output-format",
        "stream-json",
        "--force",
        "--approve-mcps",
        "--model",
        "chosen",
      ]
      tail = resume.map { ["--resume", $0] } ?? []
    case "grok":
      base = grokArguments(task: task, workspace: workspace)
      tail = resume.map { ["-r", $0] } ?? []
    default:
      base = [
        "run",
        "--format",
        "json",
        "--auto",
        task,
        "-m",
        "nvidia/chosen",
        "--variant",
        "low",
        "--dir",
        workspace,
      ]
      tail = resume.map { ["--session", $0] } ?? []
    }
    return base + tail
  }

  static func claudeArguments(standing: String, config: String) -> [String] {
    [
      "-p",
      "--input-format",
      "stream-json",
      "--output-format",
      "stream-json",
      "--verbose",
      "--permission-mode",
      "dontAsk",
      "--allowed-tools",
      "Read",
      "Write",
      "Edit",
      "Bash",
      "--strict-mcp-config",
      "--model",
      "chosen",
      "--effort",
      "low",
      "--append-system-prompt-file",
      standing,
      "--mcp-config",
      config,
      "--allowed-tools",
      "mcp__worker",
      "--allowed-tools",
      "mcp__x",
    ]
  }

  static func codexArguments(workspace: String) -> [String] {
    [
      "exec",
      "--json",
      "--ignore-user-config",
      "--dangerously-bypass-approvals-and-sandbox",
      "--skip-git-repo-check",
      "-m",
      "chosen",
      "-c",
      "model_reasoning_effort=low",
      "-C",
      workspace,
      "-c",
      "mcp_servers.worker.command=\"/unused\"",
      "-c",
      "mcp_servers.worker.args=[\"worker\"]",
      "-c",
      "mcp_servers.x.command=\"/bin/echo\"",
      "-c",
      "mcp_servers.x.args=[\"hello\"]",
    ]
    // CONFIG finding: the unchanged configured row lacks the required stdin '-' tail.
  }

  static func grokArguments(task: String, workspace: String) -> [String] {
    [
      "-p",
      task,
      "--output-format",
      "streaming-messages-json",
      "--no-auto-update",
      "--always-approve",
      "--trust",
      "-m",
      "chosen",
      "--reasoning-effort",
      "low",
      "--cwd",
      workspace,
    ]
  }
}
