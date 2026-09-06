//: @use-case:workers.invocation.a_standing_file_is_named_and_its_args_appended
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a_standing_file_is_named_and_its_args_appended")
struct AStandingFileIsNamedAndItsArgsAppendedTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  @Test func `a standing file is named from its template and its args appended, filled`() throws {
    var row = Self.row()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--append-system-prompt-file", "{standing_file}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "t", workspace: "/private/var/w", hasStandingText: true),
    )
    #expect(line.standingFile == "/private/var/w/.cowork-standing.md")
    #expect(line.arguments == [
      "-p",
      "t",
      "--append-system-prompt-file",
      "/private/var/w/.cowork-standing.md",
    ])
    #expect(line.workingDirectory == "/private/var/w")
  }
}

// MARK: - Helpers

private extension AStandingFileIsNamedAndItsArgsAppendedTests {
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

//: @use-case:end workers.invocation.a_standing_file_is_named_and_its_args_appended
