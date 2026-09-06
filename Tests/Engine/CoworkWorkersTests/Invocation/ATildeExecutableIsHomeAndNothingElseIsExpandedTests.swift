//: @use-case:workers.invocation.a_tilde_executable_is_home_and_nothing_else_is_expanded
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a_tilde_executable_is_home_and_nothing_else_is_expanded")
struct ATildeExecutableIsHomeAndNothingElseIsExpandedTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  @Test func `a tilde executable is the user's home, and nothing else is expanded`() throws {
    var row = Self.row()
    row.executable = "~/.local/bin/c"
    #expect(try builder.build(row, for: Self.request).executable.hasSuffix("/.local/bin/c"))
    #expect(try !(builder.build(row, for: Self.request).executable.hasPrefix("~")))
    row.executable = "/opt/~/c"
    #expect(try builder.build(row, for: Self.request).executable == "/opt/~/c")
    row.executable = "$HOME/c"
    #expect(try builder.build(row, for: Self.request).executable == "$HOME/c")
  }
}

// MARK: - Helpers

private extension ATildeExecutableIsHomeAndNothingElseIsExpandedTests {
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

//: @use-case:end workers.invocation.a_tilde_executable_is_home_and_nothing_else_is_expanded
