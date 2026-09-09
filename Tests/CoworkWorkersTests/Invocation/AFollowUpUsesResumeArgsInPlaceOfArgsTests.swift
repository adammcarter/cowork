//: @use-case:workers.invocation.a_follow_up_uses_resume_args_in_place_of_args
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a_follow_up_uses_resume_args_in_place_of_args")
struct AFollowUpUsesResumeArgsInPlaceOfArgsTests {
  let builder: any InvocationBuilding = InvocationBuilder()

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
      "/work space/standing.md",
      "--session-resume",
      "opaque/雪",
    ])
    #expect(invocation.continuationArguments == [
      "--session-resume",
      "opaque/雪",
    ])
    #expect(invocation.stdinTask == request.task)
  }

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

//: @use-case:end workers.invocation.a_follow_up_uses_resume_args_in_place_of_args
