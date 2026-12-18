import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A standing file is written at the path the invocation named, with the
/// standing text, before spawn.
@Suite("workers.launch.a-standing-file-is-written-before-launch", .timeLimit(.minutes(1)))
struct AStandingFileIsWrittenBeforeLaunchTests {
  // @use-case:workers.launch.a-standing-file-is-written-before-launch#unit-tests.the-standing-file-holds-the-text-at-the-named-path-when-spawn-runs
  @Test func `the standing file holds the text at the named path when spawn runs`() async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let stage = LaunchStage(row: row, script: .init(lingers: .seconds(5)))
    let carrier = stage.files.standingDirectory(for: stage.id) + "/.cowork-standing.md"
    let handle = try await stage.launch(stage.request(
      workspace: "/private/var/w", standingText: "# Standing\nBe brief.",
    ))
    #expect(stage.files.written(for: stage.id)[carrier]
      == DenialRule.ahead(of: "# Standing\nBe brief."))
    #expect(!carrier.hasPrefix("/private/var/w"))
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments.contains(carrier))
    await handle.cancel()
  }

  // @use-case:end workers.launch.a-standing-file-is-written-before-launch#unit-tests.the-standing-file-holds-the-text-at-the-named-path-when-spawn-runs

  // @use-case:workers.launch.a-standing-file-is-written-before-launch#unit-tests.a-real-worker-reads-standing-text-in-the-callers-unprovisioned-workspace
  @Test(arguments: ["", "# Standing\nBe brief. 指示"])
  func `a real worker reads standing text in the callers unprovisioned workspace`(
    text: String,
  ) async throws {
    let root = try TemporaryRoot()
    let target = root.url.appending(path: ".cowork-standing.md")
    var row = CLI(
      executable: "/bin/worker",
      args: [],
      taskDelivery: .stdinRaw,
      output: .raw,
      verdict: .exitCode,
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
      spawner: Self.reader,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/bin/cowork",
      files: LaunchFileWriter(records: stage.records, scratch: root.url.path),
      clock: ManualClock(),
    )
    let handle = try await launcher.launch(
      stage.request(workspace: root.url.path, standingText: text), as: "c",
    )
    _ = try await handle.settled()
    #expect(await stage.output.read(.stdout, of: stage.id).bytes
      == Data(DenialRule.ahead(of: text).utf8))
    #expect(!FileManager.default.fileExists(atPath: target.path))
  }

  // @use-case:end workers.launch.a-standing-file-is-written-before-launch#unit-tests.a-real-worker-reads-standing-text-in-the-callers-unprovisioned-workspace

  // @use-case:workers.launch.a-standing-file-is-written-before-launch#unit-tests.empty-standing-text-leaves-cowork-s-rule-standing-on-its-own
  @Test func `empty standing text leaves cowork's rule standing on its own`() async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let stage = LaunchStage(row: row)
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    _ = try await (stage.launch(stage.request(standingText: ""))).settled()
    #expect(stage.files.written(for: stage.id)[carrier] == DenialRule.text)
  }

  // @use-case:end workers.launch.a-standing-file-is-written-before-launch#unit-tests.empty-standing-text-leaves-cowork-s-rule-standing-on-its-own

  // @use-case:workers.launch.a-standing-file-is-written-before-launch#unit-tests.no-caller-prose-still-writes-the-carrier-holding-cowork-s-rule
  @Test func `no caller prose still writes the carrier, holding cowork's rule`() async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    let stage = LaunchStage(row: row)
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    _ = try await (stage.launch(stage.request())).settled()
    #expect(stage.files.written(for: stage.id)[carrier] == DenialRule.text)
  }
  // @use-case:end workers.launch.a-standing-file-is-written-before-launch#unit-tests.no-caller-prose-still-writes-the-carrier-holding-cowork-s-rule
}

private extension AStandingFileIsWrittenBeforeLaunchTests {
  /// A worker that prints the file its first argument names, as `cat` would.
  /// The file is real; the process is not.
  static var reader: MockProgramSpawner {
    MockProgramSpawner { process in
      guard let path = process.spec.arguments.first,
            let text = FileManager.default.contents(atPath: path)
      else { return .exited(1) }
      await process.say(text)
      return .exited(0)
    }
  }
}
