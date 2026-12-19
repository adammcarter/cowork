import CoworkConfig
import CoworkContract
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a-choice-the-row-cannot-take-is-refused-by-name")
struct AChoiceTheRowCannotTakeIsRefusedByNameTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  // @use-case:workers.invocation.a-choice-the-row-cannot-take-is-refused-by-name#unit-tests.a-row-without-model-args-refuses-a-model-and-likewise-effort-and-resume
  @Test func `a row without model_args refuses a model, and likewise effort and resume`() {
    let row = Self.row()
    #expect(throws: InvocationRefusal.rowTakesNoModel) {
      try builder.build(row, for: InvocationRequest(task: "t", model: "m"))
    }
    #expect(throws: InvocationRefusal.rowTakesNoEffort) {
      try builder.build(row, for: InvocationRequest(task: "t", effort: "high"))
    }
    #expect(throws: InvocationRefusal.rowCannotResume) {
      try builder.build(row, for: InvocationRequest(task: "t", resume: "s_1"))
    }
  }
  // @use-case:end workers.invocation.a-choice-the-row-cannot-take-is-refused-by-name#unit-tests.a-row-without-model-args-refuses-a-model-and-likewise-effort-and-resume
}

// MARK: - Helpers

private extension AChoiceTheRowCannotTakeIsRefusedByNameTests {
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
