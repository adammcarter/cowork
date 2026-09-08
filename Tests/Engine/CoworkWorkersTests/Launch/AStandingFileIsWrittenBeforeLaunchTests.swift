//: @use-case:workers.launch.a_standing_file_is_written_before_launch
import CoworkConfig
import CoworkRecords
import Foundation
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

  @Test(arguments: ["", "# Standing\nBe brief. 指示"])
  func `a real worker reads standing text in the callers unprovisioned workspace`(
    text: String,
  ) async throws {
    let root = try TemporaryRoot()
    let target = root.url.appending(path: ".cowork-standing.md")
    var row = CLI(
      executable: "/bin/cat", args: [], taskDelivery: .stdinRaw, output: .raw, verdict: .exitCode,
    )
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["{standing_file}"]
    let stage = LaunchStage(row: row)
    let launcher: any Launching = Launcher(
      configuration: Configuration(
        schemaVersion: 1, general: General(attachment: .attached), clis: ["c": row],
      ),
      records: stage.records,
      output: stage.output,
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/bin/cowork",
    )
    let handle = try await launcher.launch(
      stage.request(workspace: root.url.path, standingText: text), as: "c",
    )
    _ = try await handle.settled()
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(text.utf8))
    #expect(!FileManager.default.fileExists(atPath: target.path))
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
