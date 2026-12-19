import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The spawner receives exactly what the invocation, environment and stdin
/// builders say, item for item.
@Suite("workers.launch.the-worker-gets-what-the-pure-pieces-built", .timeLimit(.minutes(1)))
struct TheWorkerGetsWhatThePurePiecesBuiltTests {
  // @use-case:workers.launch.the-worker-gets-what-the-pure-pieces-built#unit-tests.argv-environment-stdin-and-directory-match-the-pure-pieces
  @Test func `argv, environment, stdin and directory match the pure pieces`() async throws {
    var row = LaunchStage.minimalRow()
    row.modelArgs = ["--model", "{model}"]
    row.environment = ["QUIET": "1", "AGENT": "{model}"]
    row.credential = CredentialReference(variable: "C_KEY")
    let stage = LaunchStage(row: row, shell: ["C_KEY": "k", "OTHER": "x"])
    let request = stage.request(
      task: "line\nbreak $(x)",
      model: "opus",
      workspace: "/private/var/w s",
    )
    _ = try await (stage.launch(request)).settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.executable == "/bin/c")
    #expect(spec.arguments
      == ["-p", DenialRule.ahead(of: "line\nbreak $(x)"), "--model", "opus"])
    #expect(spec.environment == [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "QUIET": "1", "AGENT": "opus", "C_KEY": "k",
    ])
    #expect(spec.workingDirectory == "/private/var/w s")
    #expect(spec.stdin == nil, "argv delivery feeds nothing")
  }

  // @use-case:end workers.launch.the-worker-gets-what-the-pure-pieces-built#unit-tests.argv-environment-stdin-and-directory-match-the-pure-pieces

  // @use-case:workers.launch.the-worker-gets-what-the-pure-pieces-built#unit-tests.a-stdin-row-is-fed-the-shaped-task-and-nothing-in-argv
  @Test func `a stdin row is fed the shaped task and nothing in argv`() async throws {
    var row = LaunchStage.minimalRow()
    row.args = ["-p"]
    row.taskDelivery = .stdinRaw
    let stage = LaunchStage(row: row)
    _ = try await (stage.launch(stage.request(task: "the task"))).settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments == ["-p"])
    #expect(spec.stdin == Data(DenialRule.ahead(of: "the task").utf8))
  }

  // @use-case:end workers.launch.the-worker-gets-what-the-pure-pieces-built#unit-tests.a-stdin-row-is-fed-the-shaped-task-and-nothing-in-argv

  // @use-case:workers.launch.the-worker-gets-what-the-pure-pieces-built#unit-tests.the-whole-launch-hands-the-spawner-what-the-pieces-built
  @Test func `the whole launch hands the spawner what the pieces built`() async throws {
    var row = LaunchStage.minimalRow()
    row.environment = ["FROM_ROW": "yes"]
    let records = MemoryRecordStore()
    let spawner = MockSpawner()
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": row],
      ),
      records: records,
      output: MemoryOutputStore(records: records),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
    )
    var random = SeededGenerator(seed: 2)
    let id = DispatchID(minting: &random, at: 2)
    let request = LaunchRequest(
      id: id,
      intent: "Real",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "λ 🙂"),
    )
    let ending = try await (launcher.launch(request, as: "c")).settled()
    #expect(ending.state == .succeeded)
    let spec = try #require(await spawner.specs.first)
    #expect(spec.executable == row.executable)
    #expect(spec.arguments == ["-p", DenialRule.ahead(of: "λ 🙂")])
    #expect(spec.environment["FROM_ROW"] == "yes")
    #expect(spec.environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
  }
  // @use-case:end workers.launch.the-worker-gets-what-the-pure-pieces-built#unit-tests.the-whole-launch-hands-the-spawner-what-the-pieces-built
}
