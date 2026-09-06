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

  @Test func `a follow-up uses resume_args in place of args, and still takes model and effort`(
  ) throws {
    var row = Self.row()
    row.resumeArgs = ["--resume", "{resume}"]
    row.continuationField = "session_id"
    row.modelArgs = ["-m", "{model}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "more", model: "opus", resume: "s_9"),
    )
    #expect(
      line.arguments == ["--resume", "s_9", "-m", "opus"],
      "argv delivery with no {task} slot in resume_args: the task is not spliced in",
    )
  }
}

// MARK: - Helpers

private extension AFollowUpUsesResumeArgsInPlaceOfArgsTests {
  static let request = InvocationRequest(task: "t")

  static func row() -> CLI {
    CLI(
      executable: "/bin/c",
      args: ["-p", "{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
  }
}

//: @use-case:end workers.invocation.a_follow_up_uses_resume_args_in_place_of_args
