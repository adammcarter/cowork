//: @use-case:workers.invocation.standing_args_are_appended_only_when_a_standing_file_is_written
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// Never tell a program to read a file cowork did not write. Measured on the
/// owner's real claude row: with no standing text the args were appended
/// anyway and claude exited 1 at once, "Append system prompt file not found".
@Suite("workers.invocation.standing_args_are_appended_only_when_a_standing_file_is_written")
struct StandingArgsAreAppendedOnlyWhenAStandingFileIsWrittenTests {
  @Test func `with standing text the file is named and the args appended`() throws {
    let line = try InvocationBuilder().build(
      row(),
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
  }

  @Test func `with no caller prose the carrier is still named, because cowork writes one`(
  ) throws {
    let line = try InvocationBuilder().build(
      row(), for: InvocationRequest(task: "t", standingDirectory: "/records/standing/d"),
    )
    #expect(line.standingFile == "/records/standing/d/.cowork-standing.md")
    #expect(line.arguments.last == "/records/standing/d/.cowork-standing.md")
  }

  @Test func `a row that cannot carry standing text is never told to read one`() throws {
    let line = try InvocationBuilder().build(
      LaunchStage.minimalRow(),
      for: InvocationRequest(task: "t", standingDirectory: "/records/standing/d"),
    )
    #expect(line.standingFile == nil)
    #expect(line.arguments == ["-p", "t"])
  }

  @Test func `the launcher writes the file it tells the program to read`() async throws {
    let stage = LaunchStage(row: row())
    _ = try await (stage.launch(stage.request())).settled()
    let spec = try #require(await stage.spawner.specs.first)
    let carrier = stage.files.standingDirectory(for: stage.id) + "/.cowork-standing.md"
    #expect(spec.arguments == ["-p", "do the thing", "--append-system-prompt-file", carrier])
    #expect(stage.files.written(for: stage.id)[carrier] != nil)
  }
}

// MARK: - Helpers

private extension StandingArgsAreAppendedOnlyWhenAStandingFileIsWrittenTests {
  func row() -> CLI {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--append-system-prompt-file", "{standing_file}"]
    return row
  }
}

//: @use-case:end workers.invocation.standing_args_are_appended_only_when_a_standing_file_is_written
