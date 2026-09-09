//: @use-case:workers.invocation.a_stdin_row_holds_the_task_for_the_launcher
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a_stdin_row_holds_the_task_for_the_launcher")
struct AStdinRowHoldsTheTaskForTheLauncherTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  @Test(arguments: [TaskDelivery.stdinRaw, .stdinJSONStreamUser])
  func `a stdin row keeps the task out of argv and hands it to the launcher`(
    delivery: TaskDelivery,
  ) throws {
    var row = Self.row()
    row.args = ["-p", "--input-format", "stream-json"]
    row.taskDelivery = delivery
    let line = try builder.build(row, for: InvocationRequest(task: "the task"))
    #expect(line.arguments == ["-p", "--input-format", "stream-json"])
    #expect(line.stdinTask == "the task")
  }
}

// MARK: - Helpers

private extension AStdinRowHoldsTheTaskForTheLauncherTests {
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

//: @use-case:end workers.invocation.a_stdin_row_holds_the_task_for_the_launcher
