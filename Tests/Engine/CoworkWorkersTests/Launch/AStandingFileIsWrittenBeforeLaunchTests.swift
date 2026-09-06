//: @use-case:workers.launch.a_standing_file_is_written_before_launch
import Testing
import TestSupport
@testable import CoworkWorkers

/// A standing file is written at the path the invocation named, with the
/// standing text, before spawn.
@Suite("workers.launch.a_standing_file_is_written_before_launch")
struct AStandingFileIsWrittenBeforeLaunchTests {
  @Test func `the standing file holds the text at the named path when spawn runs`() async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let stage = LaunchStage(row: row, script: .init(lingers: .seconds(5)))
    let handle = try await stage.launch(stage.request(
      workspace: "/private/var/w", standingText: "# Standing\nBe brief.",
    ))
    #expect(stage.files
      .written(for: stage.id)["/private/var/w/.cowork-standing.md"] == "# Standing\nBe brief.")
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments.contains("/private/var/w/.cowork-standing.md"))
    await handle.cancel()
  }

  @Test func `empty standing text still writes the file, empty`() async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "/tmp/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let stage = LaunchStage(row: row)
    _ = try await (stage.launch(stage.request(standingText: ""))).settled()
    #expect(stage.files.written(for: stage.id)["/tmp/s.md"]?.isEmpty == true)
  }

  @Test func `no standing text means no file is written`() async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "/tmp/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let stage = LaunchStage(row: row)
    _ = try await (stage.launch(stage.request())).settled()
    #expect(stage.files.written(for: stage.id).isEmpty)
  }
}

//: @use-case:end workers.launch.a_standing_file_is_written_before_launch
