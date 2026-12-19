import CoworkConfig
import CoworkContract
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.the-task-is-exactly-one-argument")
struct TheTaskIsExactlyOneArgumentTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  // @use-case:workers.invocation.the-task-is-exactly-one-argument#unit-tests.the-task-occupies-exactly-one-argument-whatever-it-holds
  @Test(arguments: Hostile.strings.filter { !$0.isEmpty })
  func `the task occupies exactly one argument whatever it holds`(task: String) throws {
    let line = try builder.build(Self.row(), for: InvocationRequest(task: task))
    #expect(line.arguments == ["-p", task])
  }

  // @use-case:end workers.invocation.the-task-is-exactly-one-argument#unit-tests.the-task-occupies-exactly-one-argument-whatever-it-holds

  // @use-case:workers.invocation.the-task-is-exactly-one-argument#unit-tests.an-empty-task-is-refused-because-it-is-a-dispatch-with-nothing-to-do
  @Test func `an empty task is refused, because it is a dispatch with nothing to do`() {
    #expect(throws: InvocationRefusal.emptyTask) { try builder.build(
      Self.row(),
      for: InvocationRequest(task: ""),
    ) }
  }

  // @use-case:end workers.invocation.the-task-is-exactly-one-argument#unit-tests.an-empty-task-is-refused-because-it-is-a-dispatch-with-nothing-to-do

  // @use-case:workers.invocation.the-task-is-exactly-one-argument#unit-tests.only-a-whole-task-element-is-replaced-task-inside-a-word-is-left
  @Test func `only a whole {task} element is replaced; {task} inside a word is left`() throws {
    var row = Self.row()
    row.args = ["--prefix={task}", "{task}", "{task}-suffix"]
    let line = try builder.build(row, for: InvocationRequest(task: "T"))
    #expect(line.arguments == ["--prefix={task}", "T", "{task}-suffix"])
  }
  // @use-case:end workers.invocation.the-task-is-exactly-one-argument#unit-tests.only-a-whole-task-element-is-replaced-task-inside-a-word-is-left
}

// MARK: - Helpers

private extension TheTaskIsExactlyOneArgumentTests {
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
