import CoworkConfig
import CoworkContract
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a-standing-file-is-named-and-its-args-appended")
struct AStandingFileIsNamedAndItsArgsAppendedTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  // @use-case:workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.a-standing-file-is-named-from-its-template-and-its-args-appended-filled
  @Test func `a standing file is named from its template and its args appended, filled`() throws {
    var row = Self.row()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--append-system-prompt-file", "{standing_file}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(
        task: "t",
        workspace: "/private/var/w",
        hasStandingText: true,
        standingDirectory: "/records/standing/d",
      ),
    )
    #expect(line.standingFile == "/records/standing/d/.cowork-standing.md")
    #expect(line.arguments == [
      "-p",
      "t",
      "--append-system-prompt-file",
      "/records/standing/d/.cowork-standing.md",
    ])
    #expect(line.workingDirectory == "/private/var/w")
  }

  // @use-case:end workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.a-standing-file-is-named-from-its-template-and-its-args-appended-filled

  // @use-case:workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.no-prose-and-no-directory-means-no-carrier-prose-without-one-is-refused
  @Test func `no prose and no directory means no carrier; prose without one is refused`(
  ) throws {
    var row = Self.row()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--append-system-prompt-file", "{standing_file}"]
    // A capability proof supplies no standing directory and no prose.
    let proof = try builder.build(row, for: InvocationRequest(task: "t", workspace: "/w"))
    #expect(proof.standingFile == nil)
    #expect(!proof.arguments.contains("--append-system-prompt-file"))
    #expect(throws: InvocationRefusal.standingCarrierUnavailable) {
      try builder.build(
        row,
        for: InvocationRequest(task: "t", workspace: "/w", hasStandingText: true),
      )
    }
  }

  // @use-case:end workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.no-prose-and-no-directory-means-no-carrier-prose-without-one-is-refused

  // @use-case:workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.an-unconfined-dispatch-still-names-its-carrier
  @Test func `an unconfined dispatch still names its carrier`() throws {
    var row = Self.row()
    row.standingFile = "{workspace}/nested/指示.md"
    row.standingArgs = ["--rules={standing_file}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(
        task: "t",
        hasStandingText: true,
        standingDirectory: "/records/standing/d",
      ),
    )
    #expect(line.standingFile == "/records/standing/d/nested/指示.md")
    #expect(line.arguments == ["-p", "t", "--rules=/records/standing/d/nested/指示.md"])
  }

  // @use-case:end workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.an-unconfined-dispatch-still-names-its-carrier

  // @use-case:workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.a-row-whose-standing-file-is-not-a-template-is-refused-never-guessed
  @Test func `a row whose standing_file is not a template is refused, never guessed`() throws {
    var row = Self.row()
    row.standingFile = "/tmp/somebody-elses.md"
    row.standingArgs = ["--rules", "{standing_file}"]
    #expect(throws: InvocationRefusal.standingFileNotATemplate) {
      try builder.build(
        row,
        for: InvocationRequest(
          task: "t",
          hasStandingText: true,
          standingDirectory: "/records/standing/d",
        ),
      )
    }
  }
  // @use-case:end workers.invocation.a-standing-file-is-named-and-its-args-appended#unit-tests.a-row-whose-standing-file-is-not-a-template-is-refused-never-guessed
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
