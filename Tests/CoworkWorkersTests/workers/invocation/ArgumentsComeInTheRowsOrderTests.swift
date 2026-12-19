import CoworkConfig
import CoworkContract
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.arguments-come-in-the-rows-order")
struct ArgumentsComeInTheRowsOrderTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  // @use-case:workers.invocation.arguments-come-in-the-rows-order#unit-tests.the-minimal-row-builds-its-args-with-the-task-in-the-one-task-slot
  @Test func `the minimal row builds its args with the task in the one {task} slot`() throws {
    let line = try builder.build(Self.row(), for: InvocationRequest(task: "say hi"))
    #expect(line.executable == "/bin/c")
    #expect(line.arguments == ["-p", "say hi"])
    #expect(line.workingDirectory == nil)
    #expect(line.stdinTask == nil)
    #expect(line.standingFile == nil)
  }

  // @use-case:end workers.invocation.arguments-come-in-the-rows-order#unit-tests.the-minimal-row-builds-its-args-with-the-task-in-the-one-task-slot

  // @use-case:workers.invocation.arguments-come-in-the-rows-order#unit-tests.model-and-effort-args-are-appended-filled-only-when-asked-for
  @Test func `model and effort args are appended, filled, only when asked for`() throws {
    var row = Self.row()
    row.modelArgs = ["--model", "{model}"]
    row.effortArgs = ["--effort={effort}"]
    #expect(try builder.build(row, for: InvocationRequest(task: "t")).arguments == ["-p", "t"])
    let both = try builder.build(
      row,
      for: InvocationRequest(task: "t", model: "opus", effort: "high"),
    )
    #expect(both.arguments == ["-p", "t", "--model", "opus", "--effort=high"])
    let onlyModel = try builder.build(row, for: InvocationRequest(task: "t", model: "opus"))
    #expect(onlyModel.arguments == ["-p", "t", "--model", "opus"])
  }

  // @use-case:end workers.invocation.arguments-come-in-the-rows-order#unit-tests.model-and-effort-args-are-appended-filled-only-when-asked-for

  // @use-case:workers.invocation.arguments-come-in-the-rows-order#unit-tests.order-is-the-row-s-order-args-model-effort-workspace-standing
  @Test func `order is the row's order: args, model, effort, workspace, standing`() throws {
    var row = Self.row()
    row.args = ["{task}"]
    row.modelArgs = ["M{model}"]
    row.effortArgs = ["E{effort}"]
    row.workspaceArgs = ["W{workspace}"]
    row.standingFile = "{workspace}/S"
    row.standingArgs = ["F{standing_file}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(
        task: "t",
        model: "m",
        effort: "e",
        workspace: "/w",
        hasStandingText: true,
        standingDirectory: "/records/standing/d",
      ),
    )
    #expect(line.arguments == ["t", "Mm", "Ee", "W/w", "F/records/standing/d/S"])
  }

  // @use-case:end workers.invocation.arguments-come-in-the-rows-order#unit-tests.order-is-the-row-s-order-args-model-effort-workspace-standing

  // @use-case:workers.invocation.arguments-come-in-the-rows-order#unit-tests.a-token-with-no-value-in-this-dispatch-is-left-visible-never-blanked
  @Test func `a token with no value in this dispatch is left visible, never blanked`() throws {
    var row = Self.row()
    row.args = ["-p", "{task}", "--session={resume}"]
    let line = try builder.build(row, for: InvocationRequest(task: "t"))
    #expect(line.arguments == ["-p", "t", "--session={resume}"])
  }
  // @use-case:end workers.invocation.arguments-come-in-the-rows-order#unit-tests.a-token-with-no-value-in-this-dispatch-is-left-visible-never-blanked
}

// MARK: - Helpers

private extension ArgumentsComeInTheRowsOrderTests {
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
